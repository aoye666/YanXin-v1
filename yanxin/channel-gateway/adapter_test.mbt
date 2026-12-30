///|
/// 测试用假适配器：无网络，验证 trait 分派 / 写队列 / degraded 阈值。
priv struct FakeAdapter {
  protocol : String
  mut status : AdapterStatus
  sent : Array[String]
  mut fail_start : Bool
}

///|
fn fake_adapter(protocol : String) -> FakeAdapter {
  { protocol, status: Starting, sent: [], fail_start: false }
}

///|
impl ChannelAdapter for FakeAdapter with fn protocol_name(
  self : FakeAdapter,
) -> String {
  self.protocol
}

///|
impl ChannelAdapter for FakeAdapter with fn capability(
  self : FakeAdapter,
) -> CapabilityMatrix {
  CapabilityMatrix::for_channel(self.protocol)
}

///|
impl ChannelAdapter for FakeAdapter with fn connect_url(
  self : FakeAdapter,
  account : ChannelAccount,
) -> String {
  account.endpoint
}

///|
impl ChannelAdapter for FakeAdapter with fn parse_event(
  self : FakeAdapter,
  payload : String,
  account_id : String,
) -> MessageEvent? {
  parse_for_protocol(self.protocol, payload, account_id)
}

///|
impl ChannelAdapter for FakeAdapter with fn encode_action(
  self : FakeAdapter,
  action : BotAction,
) -> Json raise ChannelError {
  encode_for_protocol(self.protocol, action)
}

///|
impl ChannelAdapter for FakeAdapter with fn heartbeat_interval_ms(
  self : FakeAdapter,
) -> Int32 {
  41_250
}

///|
impl ChannelAdapter for FakeAdapter with fn heartbeat_payload(
  self : FakeAdapter,
  seq : Int32?,
  _session_id : String,
) -> String? {
  Some(qqofficial_heartbeat_payload(seq))
}

///|
impl ChannelAdapter for FakeAdapter with fn identify_payload(
  self : FakeAdapter,
  token : String,
) -> String? {
  Some(qqofficial_identify_payload(token, QQ_OFFICIAL_INTENTS))
}

///|
impl ChannelAdapter for FakeAdapter with fn resume_payload(
  self : FakeAdapter,
  token : String,
  session_id : String,
  seq : Int32,
) -> String? {
  Some(qqofficial_resume_payload(token, session_id, seq))
}

///|
impl ChannelAdapter for FakeAdapter with fn status(
  self : FakeAdapter,
) -> AdapterStatus {
  self.status
}

///|
impl ChannelAdapter for FakeAdapter with fn last_error(
  self : FakeAdapter,
) -> String {
  if self.fail_start { "连接失败" } else { "" }
}

///|
impl ChannelAdapter for FakeAdapter with fn stop(
  self : FakeAdapter,
) -> Unit {
  self.status = Stopped
}

///|
impl ChannelAdapter for FakeAdapter with fn send(
  self : FakeAdapter,
  action : BotAction,
) -> Unit raise ChannelError {
  let encoded = ChannelAdapter::encode_action(self, action)
  self.sent.push(encoded.stringify())
}

///|
impl ChannelAdapter for FakeAdapter with fn start(
  self : FakeAdapter,
  _account : ChannelAccount,
  _sink : EventSink,
  _audit : @audit.AuditLog,
  _token : String,
) -> Bool {
  if self.fail_start {
    self.status = Reconnecting
    return false
  }
  self.status = Running
  true
}

///|
async test "C1/C2：ChannelAdapter trait 分派与写队列动作下行" {
  let adapter = fake_adapter("milky")
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(
      @channel-gateway.Private,
      "10001",
      [@channel-gateway.Text("你好")],
    ),
  )
  let encoded = @channel-gateway.encode_for_protocol("milky", action) catch {
    _ => fail("编码失败")
  }
  assert_true(encoded.stringify().contains("send_private_message"))
  let queue = @channel-gateway.WriteQueue::new(capacity=2)
  assert_true(
    queue.enqueue(
      @channel-gateway.DownlinkAction::new("acc-1", action),
    ),
  )
  let item = match queue.next() {
    Some(value) => value
    None => fail("应取到动作")
  }
  assert_eq(item.account_id, "acc-1")
  assert_eq(item.event, "action/send")
  let adapter_ref : &@channel-gateway.ChannelAdapter = adapter as &@channel-gateway.ChannelAdapter
  let level = @channel-gateway.ChannelAdapter::capability(adapter_ref)
    .support_for_action(item.action)
  assert_true(level is @channel-gateway.Supported)
  @channel-gateway.ChannelAdapter::send(adapter_ref, item.action) catch {
    _ => fail("发送失败")
  }
  assert_eq(adapter.sent.length(), 1)
  assert_true(adapter.sent[0].contains("你好"))
  queue.mark_dispatched()
  assert_true(queue.stats().stringify().contains("\"dispatched\":1"))
}

///|
test "C2：解析 core 下发的 action/send 两种形状" {
  let direct = @channel-gateway.parse_downlink(
    "action/send",
    Json::object({
      "account_id": Json::string("acc-1"),
      "scene": Json::string("private"),
      "target_id": Json::string("10001"),
      "segments": Json::array([
        Json::object({
          "kind": Json::string("text"),
          "text": Json::string("hi"),
        }),
      ]),
    }),
  ) catch {
    _ => fail("解析失败")
  }
  match direct {
    Some(("acc-1", @channel-gateway.BotAction::SendMessage(send))) => {
      assert_eq(send.target_id, "10001")
      assert_eq(send.segments.length(), 1)
    }
    _ => fail("应为 send_message 动作")
  }
  let nested = @channel-gateway.parse_downlink(
    "action/recall",
    Json::object({
      "account_id": Json::string("acc-2"),
      "action": Json::object({
        "action": Json::string("recall"),
        "message_id": Json::string("m-9"),
      }),
    }),
  ) catch {
    _ => fail("解析失败")
  }
  match nested {
    Some(("acc-2", @channel-gateway.BotAction::Recall(id))) => assert_eq(id, "m-9")
    _ => fail("应为 recall 动作")
  }
  let missing = @channel-gateway.parse_downlink(
    "action/send",
    Json::object({ "scene": Json::string("private") }),
  ) catch {
    _ => fail("解析失败")
  }
  assert_true(missing is None)
}

///|
test "C3/C10：心跳与 op 6 续连载荷" {
  let adapter = @channel-gateway.WsChannelAdapter::new("qq-official")
  let hb = @channel-gateway.ChannelAdapter::heartbeat_payload(
    adapter as &@channel-gateway.ChannelAdapter,
    Some(42),
    "sess-1",
  )
  assert_true((match hb {
    Some(value) => value
    None => ""
  }).contains("\"op\":1"))
  let resume = @channel-gateway.ChannelAdapter::resume_payload(
    adapter as &@channel-gateway.ChannelAdapter,
    "QQBot abc",
    "sess-1",
    42,
  )
  let resume_text = match resume {
    Some(value) => value
    None => fail("应生成 op 6 载荷")
  }
  assert_true(resume_text.contains("\"op\":6"))
  assert_true(resume_text.contains("\"session_id\":\"sess-1\""))
  assert_true(resume_text.contains("\"seq\":42"))
  let milky = @channel-gateway.WsChannelAdapter::new("milky")
  assert_true(
    @channel-gateway.ChannelAdapter::heartbeat_payload(
      milky as &@channel-gateway.ChannelAdapter,
      None,
      "",
    ) is None,
  )
}

///|
test "C7/C9：能力矩阵落库、合并与部分支持判定" {
  let db = @storage.Db::open(":memory:") catch { _ => fail("打开库失败") }
  @storage.migrate(db, [@channel-gateway.channel_migration()]) catch {
    _ => fail("迁移失败")
  }
  let registry = @channel-gateway.AccountRegistry::new(db)
  let account = @channel-gateway.ChannelAccount::new(
    "acc-cap",
    "qq-official",
    "agent-1",
  )
  registry.save(account) catch {
    _ => fail("保存账号失败")
  }
  let default_opt = registry.capability_of("acc-cap") catch {
    _ => fail("读取能力失败")
  }
  let default_cap = match default_opt {
    Some(value) => value
    None => fail("应读到默认能力")
  }
  assert_true(default_cap.level_of("group_admin") is @channel-gateway.Unsupported)
  assert_true(default_cap.level_of("voice") is @channel-gateway.Partial)
  let custom = @channel-gateway.CapabilityMatrix::new(
    text=@channel-gateway.Supported,
    image=@channel-gateway.Supported,
    group_admin=@channel-gateway.Supported,
  )
  registry.save_capability("acc-cap", custom) catch {
    _ => fail("保存能力失败")
  }
  let stored_opt = registry.capability_of("acc-cap") catch {
    _ => fail("读取能力失败")
  }
  let stored = match stored_opt {
    Some(value) => value
    None => fail("应读到落库能力")
  }
  assert_true(stored.level_of("group_admin") is @channel-gateway.Supported)
  assert_true(stored.level_of("voice") is @channel-gateway.Unsupported)
  let merged = default_cap.merge(custom)
  assert_true(merged.level_of("group_admin") is @channel-gateway.Partial)
  assert_true(merged.level_of("voice") is @channel-gateway.Partial)
  assert_true(merged.level_of("text") is @channel-gateway.Supported)
  assert_true(merged.level_of("video") is @channel-gateway.Partial)
  // 一边 Supported 一边 Unsupported → Partial（C9 合并语义，禁止静默降级）
  assert_true(merged.level_of("file") is @channel-gateway.Partial)
  let segments = [
    @channel-gateway.Text("hi"),
    @channel-gateway.Image("https://example.com/a.png", "a"),
  ]
  assert_true(stored.support_for_segments(segments) is @channel-gateway.Supported)
  let mixed = [
    @channel-gateway.Text("hi"),
    @channel-gateway.Voice("https://example.com/a.amr"),
  ]
  assert_true(default_cap.support_for_segments(mixed) is @channel-gateway.Partial)
  db.close()
}

///|
async test "C8：degraded 默认阈值 3 次连续失败生效" {
  let account = @channel-gateway.ChannelAccount::new(
    "acc-degraded",
    "milky",
    "agent-1",
    endpoint="ws://127.0.0.1:1",
  )
  let router = @channel-gateway.Router::new("agent-1")
  let adapter = fake_adapter("milky")
  adapter.fail_start = true
  let adapters : Map[String, &@channel-gateway.ChannelAdapter] = Map([
    ("acc-degraded", adapter as &@channel-gateway.ChannelAdapter),
  ])
  let audit_path = "/tmp/yanxin-console-degraded-\{@env.now()}.jsonl"
  let audit = @audit.AuditLog::new(audit_path)
  let gateway = @channel-gateway.Gateway::new(
    [account],
    router,
    async fn(_event) {  },
    audit=audit,
    backoff_base_ms=10,
    max_backoff_ms=20,
    adapters=Some(adapters),
  )
  @async.with_task_group(group => {
    gateway.run(group)
    @async.sleep(200)
  })
  assert_eq(gateway.status_of("acc-degraded"), "degraded")
  assert_eq(gateway.attempts_of("acc-degraded"), 3)
  @fs.remove(audit_path) catch {
    _ => ()
  }
}

///|
test "C10：三协议图片/文件段解析与编码" {
  let milky_payload =
    #|{"event_type":"message_receive","data":{"message_scene":"friend","peer_id":10001,"message_seq":1,"sender_id":20002,"time":1700000000,"segments":[{"type":"image","data":{"temp_url":"https://img","resource_id":"res-1"}},{"type":"file","data":{"file_name":"note.txt","file_id":"fid-1"}}]}}
  let milky_event = @channel-gateway.milky_parse_event(milky_payload, "acc-1") catch {
    _ => fail("milky 解析失败")
  }
  match milky_event {
    Some(event) => {
      assert_eq(event.segments.length(), 2)
      assert_true(event.segments[0] is @channel-gateway.Image)
      assert_true(event.segments[1] is @channel-gateway.File)
    }
    None => fail("应为消息事件")
  }
  let ob_payload =
    #|{"post_type":"message","message_type":"group","group_id":30001,"user_id":10001,"message_id":9003,"message":[{"type":"image","data":{"url":"https://img","file":"a.png"}},{"type":"file","data":{"name":"a.pdf","url":"https://file"}}]}
  let ob_event = @channel-gateway.onebot11_parse_event(ob_payload, "acc-1") catch {
    _ => fail("onebot11 解析失败")
  }
  match ob_event {
    Some(event) => {
      assert_eq(event.segments.length(), 2)
      assert_true(event.segments[0] is @channel-gateway.Image)
      assert_true(event.segments[1] is @channel-gateway.File)
    }
    None => fail("应为消息事件")
  }
  let qq_payload =
    #|{"op":0,"t":"C2C_MESSAGE_CREATE","d":{"id":"m1","content":"看附件","author":{"user_openid":"u1"},"attachments":[{"content_type":"image/png","url":"https://img"},{"content_type":"application/pdf","filename":"a.pdf","url":"https://file"}]}}
  let qq_event = @channel-gateway.qqofficial_parse_event(qq_payload, "acc-1") catch {
    _ => fail("qq-official 解析失败")
  }
  match qq_event {
    Some(event) => {
      assert_eq(event.segments.length(), 3)
      assert_true(event.segments[1] is @channel-gateway.Image)
      assert_true(event.segments[2] is @channel-gateway.File)
    }
    None => fail("应为消息事件")
  }
}

///|
async test "C2：core 下发 action/send 经 IPC 消费写队列并分派到连接" {
  let socket = "/tmp/yanxin-channel-downlink-\{@env.now()}.sock"
  let _ = @fs.remove(socket) catch { _ => () }
  let server = @ipc.IpcServer::start(socket) catch {
    _ => fail("启动假 core 失败")
  }
  let bridge = @channel-gateway.CoreBridge::connect(socket) catch {
    _ => fail("连接假 core 失败")
  }
  let account = @channel-gateway.ChannelAccount::new(
    "acc-ipc",
    "milky",
    "agent-1",
    endpoint="ws://127.0.0.1:1",
  )
  let router = @channel-gateway.Router::new("agent-1")
  let adapter = fake_adapter("milky")
  let adapters : Map[String, &@channel-gateway.ChannelAdapter] = Map([
    ("acc-ipc", adapter as &@channel-gateway.ChannelAdapter),
  ])
  let audit_path = "/tmp/yanxin-channel-downlink-\{@env.now()}.jsonl"
  let audit = @audit.AuditLog::new(audit_path)
  let gateway = @channel-gateway.Gateway::new(
    [account],
    router,
    async fn(_event) {  },
    audit=audit,
    bridge=Some(bridge),
    adapters=Some(adapters),
    backoff_base_ms=10,
  )
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.serve_once((_method, _params) => Json::object({ "ok": Json::boolean(true) })) catch {
        _ => ()
      }
    })
    gateway.run(group)
    @async.sleep(100)
    server.broadcast(
      "action/send",
      Json::object({
        "account_id": Json::string("acc-ipc"),
        "scene": Json::string("private"),
        "target_id": Json::string("10001"),
        "segments": Json::array([
          Json::object({
            "kind": Json::string("text"),
            "text": Json::string("IPC 回复"),
          }),
        ]),
      }),
    )
    @async.sleep(300)
  })
  assert_eq(adapter.sent.length(), 1)
  assert_true(adapter.sent[0].contains("IPC 回复"))
  assert_true(gateway.write_stats().stringify().contains("\"dispatched\":1"))
  bridge.close()
  server.close()
  @fs.remove(socket) catch {
    _ => ()
  }
  @fs.remove(audit_path) catch {
    _ => ()
  }
}
