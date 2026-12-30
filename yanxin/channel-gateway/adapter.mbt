///|
/// 渠道适配器 trait（C1）：协议差异收进实现，网关只依赖统一接口。
///
/// 一个账号一个适配器实例；`start` 负责建立连接、读循环与心跳（C3），
/// `send` 负责把统一 BotAction 编码并写到当前连接（C2 写队列的消费者），
/// `stop` 关闭连接但保留 `session_id` / `seq` 以便 op 6 续连（C10）。
pub(open) trait ChannelAdapter {
  fn protocol_name(self : Self) -> String
  fn capability(self : Self) -> CapabilityMatrix
  fn connect_url(self : Self, account : ChannelAccount) -> String
  fn parse_event(
    self : Self,
    payload : String,
    account_id : String,
  ) -> MessageEvent?
  fn encode_action(self : Self, action : BotAction) -> Json raise ChannelError
  fn heartbeat_interval_ms(self : Self) -> Int32
  fn heartbeat_payload(
    self : Self,
    seq : Int32?,
    session_id : String,
  ) -> String?
  fn identify_payload(self : Self, token : String) -> String?
  fn resume_payload(
    self : Self,
    token : String,
    session_id : String,
    seq : Int32,
  ) -> String?
  async fn start(
    self : Self,
    account : ChannelAccount,
    sink : EventSink,
    audit : @audit.AuditLog,
    token : String,
  ) -> Bool
  async fn send(self : Self, action : BotAction) -> Unit raise ChannelError
  fn stop(self : Self) -> Unit
  fn status(self : Self) -> AdapterStatus
  fn last_error(self : Self) -> String
}

///|
/// WebSocket 适配器实现：覆盖 Milky / OneBot 11 / QQ 官方三种协议。
///
/// 协议载荷解析与动作编码复用 `milky.mbt` / `onebot11.mbt` / `qqofficial.mbt`，
/// 连接管理、心跳、断线续连状态集中在这里，网关不再裸读写 WebSocket。
pub struct WsChannelAdapter {
  protocol : String
  mut status : AdapterStatus
  mut conn : @websocket.Conn?
  mut seq : Int32?
  /// QQ 官方 READY 帧给出的 session_id；断线后保留用于 op 6 续连。
  mut session_id : String
  /// 网关下发的心跳间隔（ms）。
  mut hello_interval_ms : Int32
  mut last_beat_ms : Double
  mut last_error : String
}

///|
pub fn WsChannelAdapter::new(protocol : String) -> WsChannelAdapter {
  {
    protocol,
    status: Starting,
    conn: None,
    seq: None,
    session_id: "",
    hello_interval_ms: 30_000,
    last_beat_ms: 0.0,
    last_error: "",
  }
}

///|
/// 按协议取适配器对象（调用方只依赖 `ChannelAdapter` trait）。
pub fn adapter_for(protocol : String) -> &ChannelAdapter {
  WsChannelAdapter::new(protocol) as &ChannelAdapter
}

///|
/// 按协议解析原始载荷（供适配器与纯函数测试共用）。
pub fn parse_for_protocol(
  protocol : String,
  payload : String,
  account_id : String,
) -> MessageEvent? {
  match protocol {
    "milky" => milky_parse_event(payload, account_id)
    "onebot11" => onebot11_parse_event(payload, account_id)
    "qq-official" => qqofficial_parse_event(payload, account_id)
    _ => None
  }
}

///|
/// 按协议编码统一动作（供适配器与 `encode_action_for` 共用）。
pub fn encode_for_protocol(
  protocol : String,
  action : BotAction,
) -> Json raise ChannelError {
  match protocol {
    "milky" => milky_encode_action(action) catch { e => raise e }
    "onebot11" => onebot11_encode_action(action) catch { e => raise e }
    "qq-official" => qqofficial_encode_action(action) catch { e => raise e }
    _ => raise channel_error("未知渠道协议：\{protocol}")
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn protocol_name(self) {
  self.protocol
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn capability(self) {
  CapabilityMatrix::for_channel(self.protocol)
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn connect_url(self, account) {
  match self.protocol {
    "milky" => account.endpoint + "/event"
    _ => account.endpoint
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn parse_event(
  self,
  payload,
  account_id,
) {
  parse_for_protocol(self.protocol, payload, account_id)
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn encode_action(self, action) {
  encode_for_protocol(self.protocol, action)
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn heartbeat_interval_ms(self) {
  if self.protocol == "qq-official" {
    if self.hello_interval_ms > 0 {
      self.hello_interval_ms
    } else {
      41_250
    }
  } else {
    30_000
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn heartbeat_payload(
  self,
  seq,
  _session_id,
) {
  if self.protocol == "qq-official" {
    Some(qqofficial_heartbeat_payload(seq))
  } else {
    // Milky / OneBot 11 走 WebSocket 协议层 ping，没有业务心跳帧。
    None
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn identify_payload(
  self,
  token,
) {
  if self.protocol == "qq-official" {
    Some(
      qqofficial_identify_payload("QQBot " + token, QQ_OFFICIAL_INTENTS),
    )
  } else {
    None
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn resume_payload(
  self,
  token,
  session_id,
  seq,
) {
  if self.protocol == "qq-official" && session_id != "" {
    Some(qqofficial_resume_payload("QQBot " + token, session_id, seq))
  } else {
    None
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn status(self) {
  self.status
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn last_error(self) {
  self.last_error
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn stop(self) {
  match self.conn {
    Some(ws) => {
      ws.close()
      self.conn = None
    }
    None => ()
  }
  self.status = Stopped
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn send(self, action) {
  let ws = match self.conn {
    Some(value) => value
    None => raise channel_error("适配器未连接：\{self.protocol}")
  }
  let encoded = ChannelAdapter::encode_action(self, action) catch { e => raise e }
  let text = match encoded {
    Object(fields) =>
      match fields.get("frame") {
        Some(String(frame)) => frame
        _ => encoded.stringify()
      }
    _ => encoded.stringify()
  }
  ws.send_text(text) catch {
    _ => raise channel_error("动作发送失败：\{self.protocol}")
  }
}

///|
pub impl ChannelAdapter for WsChannelAdapter with fn start(
  self,
  account,
  sink,
  audit,
  token,
) {
  let url = ChannelAdapter::connect_url(self, account)
  let ws = @websocket.connect(url) catch {
    _ => {
      self.last_error = "连接失败：\{url}"
      self.status = Reconnecting
      return false
    }
  }
  self.conn = Some(ws)
  self.status = Running
  self.last_error = ""
  let alive : Ref[Bool] = Ref(true)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => ws_heartbeat(self, ws, alive))
    ws_read_loop(self, account, ws, sink, audit, token)
    alive.val = false
  })
  ws.close()
  self.conn = None
  self.status = Reconnecting
  true
}

///|
/// 心跳协程（C3）：QQ 官方按 Hello 间隔发 op 1（带最新 seq）；
/// Milky / OneBot 11 每 30s 发一次 WebSocket ping。
async fn ws_heartbeat(
  adapter : WsChannelAdapter,
  ws : @websocket.Conn,
  alive : Ref[Bool],
) -> Unit {
  for ;; {
    @async.sleep(1000)
    if !alive.val {
      return
    }
    let interval = ChannelAdapter::heartbeat_interval_ms(adapter)
    let now = @env.now().to_double()
    if adapter.last_beat_ms > 0.0 && now - adapter.last_beat_ms < interval.to_double() {
      continue
    }
    adapter.last_beat_ms = now
    match ChannelAdapter::heartbeat_payload(
      adapter,
      adapter.seq,
      adapter.session_id,
    ) {
      Some(payload) =>
        ws.send_text(payload) catch {
          _ => return
        }
      None =>
        ws.ping() catch {
          _ => return
        }
    }
  }
}

///|
/// 读循环：分发协议控制帧、解析消息、解析失败写审计（C4）。
async fn ws_read_loop(
  adapter : WsChannelAdapter,
  account : ChannelAccount,
  ws : @websocket.Conn,
  sink : EventSink,
  audit : @audit.AuditLog,
  token : String,
) -> Unit {
  for ;; {
    let message = ws.recv() catch { _ => return }
    let text = message.read_all().text() catch { _ => continue }
    if text == "" {
      continue
    }
    if adapter.protocol == "qq-official" &&
      qqofficial_control_frame(adapter, ws, text, token) {
      continue
    }
    match ChannelAdapter::parse_event(adapter, text, account.id) {
      Some(event) => {
        (sink)(event) catch {
          _ => ()
        }
      }
      None => {
        adapter.last_error = "消息解析失败"
        let preview = if text.length() > 500 {
          text[:500].to_owned()
        } else {
          text
        }
        @audit.AuditLog::append(
          audit,
          Json::object({
            "event": Json::string("channel.parse_failed"),
            "account_id": Json::string(account.id),
            "protocol": Json::string(account.protocol),
            "raw_preview": Json::string(preview),
            "raw_chars": Json::number(text.length().to_double()),
            "at_ms": Json::number(@env.now().to_double()),
          }),
        ) catch {
          _ => ()
        }
      }
    }
  }
}

///|
/// QQ 官方控制帧：Hello(op 10) 决定 op 2 identify / op 6 resume，
/// dispatch(op 0) 跟踪 seq 与 session_id，op 7 / op 9 触发重连（C10）。
/// 返回 true 表示控制帧已消费，不再进消息解析器。
async fn qqofficial_control_frame(
  adapter : WsChannelAdapter,
  ws : @websocket.Conn,
  text : String,
  token : String,
) -> Bool {
  let op = qqofficial_frame_op(text)
  if op == 10 {
    adapter.hello_interval_ms = match qqofficial_parse_hello(text) {
      Some(value) => value
      None => 41_250
    }
    adapter.last_beat_ms = @env.now().to_double()
    let payload = match adapter.seq {
      Some(seq) if adapter.session_id != "" =>
        match ChannelAdapter::resume_payload(
          adapter,
          token,
          adapter.session_id,
          seq,
        ) {
          Some(value) => value
          None => match ChannelAdapter::identify_payload(adapter, token) {
            Some(value) => value
            None => return true
          }
        }
      _ =>
        match ChannelAdapter::identify_payload(adapter, token) {
          Some(value) => value
          None => return true
        }
    }
    ws.send_text(payload) catch {
      _ => ws.close()
    }
    return true
  }
  if op == 0 {
    match qqofficial_frame_seq(text) {
      Some(value) => adapter.seq = Some(value)
      None => ()
    }
    let kind = qqofficial_dispatch_kind(text)
    if kind == "READY" {
      adapter.session_id = qqofficial_ready_session(text)
      return true
    }
    if kind == "RESUMED" {
      return true
    }
    return false
  }
  if op == 7 || op == 9 {
    if op == 9 && text.contains("\"d\":false") {
      // 会话失效，必须重新 identify；否则下次仍可用 op 6 续连。
      adapter.session_id = ""
      adapter.seq = None
    }
    ws.close()
    return true
  }
  // op 11 心跳 ACK 与其它控制帧忽略。
  op != 0
}
