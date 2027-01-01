///|
/// 渠道运行时：把 `channel_accounts` 里启用的账号真的连上去。
///
/// 三种协议都在这里跑：**QQ 官方**（WebSocket 网关 + REST 被动回复）、
/// **Milky**（`{endpoint}/event` 事件流 + HTTP API 发送）、**OneBot 11**
/// （WebSocket 收发）。解析与编码一律走 `channel-gateway` 的统一模型：
///
/// ```text
/// 协议端 ──► 本进程（收发 / 重连 / 解析） ──► agent-engine 跑一轮 ──► 协议端回复
/// ```
///
/// 安全边界：**群聊不给任何工具**（群会话里谁都能说话），主人私聊才给内置
/// 工具表；渠道消息来自网络，而内置工具里有 `shell` / `write_file`。
/// 主人的危险工具仍受审批门约束（`shell` 会被拦成 needs_approval）。

///|
/// QQ 官方机器人凭据：vault 里 `key_ref` 指向一段 JSON。
///
/// 为什么不拆成两列：`channel_accounts` 只有 `key_ref` 一个凭据位，
/// 而 QQ 官方要 appId + appSecret 两件套，打包成一段 JSON 最省事，
/// 也不会把 secret 落到 `config.yml` / 数据库里。
pub struct QqCredentials {
  app_id : String
  app_secret : String
  environment : String
}

///|
pub fn QqCredentials::new(
  app_id : String,
  app_secret : String,
  environment : String,
) -> QqCredentials {
  { app_id, app_secret, environment, }
}

///|
/// 从 vault 读 QQ 凭据；`environment` 由账号的 `endpoint` 给（production / sandbox）。
pub async fn read_qq_credentials(
  data_dir : String,
  key_ref : String,
  environment : String,
) -> QqCredentials? {
  guard key_ref != "" else { return None }
  let raw = lookup_api_key(data_dir, key_ref) catch { _ => "" }
  if raw == "" {
    return None
  }
  let parsed = @json.parse(raw) catch { _ => return None }
  let fields = match parsed {
    Object(fields) => fields
    _ => return None
  }
  let app_id = json_text(fields, "app_id")
  let app_secret = json_text(fields, "app_secret")
  if app_id == "" || app_secret == "" {
    return None
  }
  let env = if environment == "sandbox" { "sandbox" } else { "production" }
  Some({ app_id, app_secret, environment: env, })
}

///|
fn json_text(fields : Map[String, Json], key : String) -> String {
  match fields.get(key) {
    Some(String(value)) => value
    _ => ""
  }
}

///|
/// 一次 HTTP 调用的结果（错误收敛成值，才能塞进 `with_timeout_opt`）。
priv enum HttpCall {
  CallOk(String)
  CallFailed(String)
}

///|
/// 一次 GET，错误收敛成 `HttpCall`（noraise，供超时包装用）。
async fn http_get_once(
  url : String,
  headers : Map[@http.CaseInsensitiveString, String],
) -> HttpCall noraise {
  let pair = @http.get(url, headers~) catch {
    _ => return HttpCall::CallFailed("请求失败")
  }
  let (response, data) = pair
  let text = data.text() catch { _ => "" }
  if response.code < 200 || response.code >= 300 {
    return HttpCall::CallFailed("HTTP \{response.code}：\{text}")
  }
  HttpCall::CallOk(text)
}

///|
/// 一次 POST，错误收敛成 `HttpCall`。
async fn http_post_once(
  url : String,
  body : String,
  headers : Map[@http.CaseInsensitiveString, String],
) -> HttpCall noraise {
  let pair = @http.post(url, body, headers~) catch {
    _ => return HttpCall::CallFailed("请求失败")
  }
  let (response, data) = pair
  let text = data.text() catch { _ => "" }
  if response.code < 200 || response.code >= 300 {
    return HttpCall::CallFailed("HTTP \{response.code}：\{text}")
  }
  HttpCall::CallOk(text)
}

///|
async fn http_call(
  method : @http.RequestMethod,
  url : String,
  headers : Map[String, String],
  body : String,
  timeout_ms : Int32,
) -> HttpCall {
  let translated : Map[@http.CaseInsensitiveString, String] = Map([])
  for name, value in headers {
    translated[@http.CaseInsensitiveString(name)] = value
  }
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    match method {
      Get => http_get_once(url, translated)
      _ => http_post_once(url, body, translated)
    }
  })
  match outcome {
    Some(value) => value
    None => HttpCall::CallFailed("请求超时")
  }
}

///|
/// 取 access token。
async fn qq_fetch_token(credentials : QqCredentials) -> String? noraise {
  let body = Json::object({
    "appId": Json::string(credentials.app_id),
    "clientSecret": Json::string(credentials.app_secret),
  }).stringify()
  let headers : Map[String, String] = Map([("content-type", "application/json")])
  let outcome = http_call(
    @http.RequestMethod::Post,
    @channel-gateway.qqofficial_token_url(),
    headers,
    body,
    20_000,
  ) catch {
    _ => HttpCall::CallFailed("请求失败")
  }
  match outcome {
    CallFailed(_) => None
    CallOk(text) => {
      let parsed = @json.parse(text) catch { _ => return None }
      match parsed {
        Object(fields) =>
          match fields.get("access_token") {
            Some(String(token)) if token != "" => Some(token)
            _ => None
          }
        _ => None
      }
    }
  }
}

///|
/// 用 token 换 WebSocket 网关地址。
async fn qq_fetch_gateway(
  credentials : QqCredentials,
  token : String,
) -> String? noraise {
  let headers : Map[String, String] = Map([("Authorization", "QQBot " + token)])
  let outcome = http_call(
    @http.RequestMethod::Get,
    @channel-gateway.qqofficial_gateway_url(credentials.environment),
    headers,
    "",
    20_000,
  ) catch {
    _ => HttpCall::CallFailed("请求失败")
  }
  match outcome {
    CallFailed(_) => None
    CallOk(text) => {
      let parsed = @json.parse(text) catch { _ => return None }
      match parsed {
        Object(fields) =>
          match fields.get("url") {
            Some(String(url)) if url != "" => Some(url)
            _ => None
          }
        _ => None
      }
    }
  }
}

///|
/// 一条连接的运行状态（心跳协程要读 `seq` / `interval_ms`，所以用可变结构共享）。
struct QqLink {
  ws : @websocket.Conn
  mut seq : Int32?
  mut session_id : String
  /// 网关下发的心跳间隔（ms）；0 表示还没收到 Hello。
  mut interval_ms : Int32
  /// 上次心跳的时间戳（ms）。
  mut last_beat_ms : Double
}

///|
/// 连接级共享的 token 盒子：QQ access token 有效期约 2 小时，而 WebSocket
/// 连接可以活得更久（心跳不校验 token）；REST 回复遇到 401 时刷新并写回，
/// 后续事件直接用新 token，不用等断线重连。
pub struct QqTokenBox {
  /// 包内可读写；包外只能通过 `QqTokenBox::new` 构造。
  mut value : String
}

///|
pub fn QqTokenBox::new(value : String) -> QqTokenBox {
  { value }
}

///|
/// 心跳协程：按网关下发的间隔发 `op 1`（实测 41250ms，别硬编码 30s）。
async fn qq_heartbeat(link : QqLink) -> Unit {
  for ;; {
    @async.sleep(1000)
    let interval = link.interval_ms
    if interval <= 0 {
      continue
    }
    let now = @env.now().to_double()
    if now - link.last_beat_ms < interval.to_double() {
      continue
    }
    link.last_beat_ms = now
    let payload = @channel-gateway.qqofficial_heartbeat_payload(link.seq)
    link.ws.send_text(payload) catch {
      _ => return
    }
  }
}

///|
/// QQ 官方被动回复：私聊 `POST /v2/users/{openid}/messages`、
/// 群 `POST /v2/groups/{group_openid}/messages`（两者都必须带 msg_id）。
///
/// 路径与请求体由 `channel-gateway` 的动作编码生成，不在控制台里重复协议细节。
/// `Authorization` 过期（HTTP 401）时刷新 token 重试一次并写回盒子。
async fn qq_send_passive(
  app : ConsoleApp,
  credentials : QqCredentials,
  tokens : QqTokenBox,
  scene : @channel-gateway.MessageScene,
  target_id : String,
  msg_id : String,
  content : String,
) -> Bool noraise {
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(
      scene,
      target_id,
      [@channel-gateway.Text(content)],
      reply_to=msg_id,
    ),
  )
  let encoded = @channel-gateway.encode_action_for(
    "qq-official",
    action.to_json(),
  ) catch {
    _ => return false
  }
  // encode_action_for 返回 {"protocol": ..., "request": <协议请求>}，
  // path / body 在 request 子对象里，不能从顶层取。
  let request = match encoded {
    Object(fields) =>
      match fields.get("request") {
        Some(value) => value
        None => return false
      }
    _ => return false
  }
  let (path, body) = match request {
    Object(fields) => {
      let body_text = match fields.get("body") {
        Some(value) => value.stringify()
        None => "{}"
      }
      (json_text(fields, "path"), body_text)
    }
    _ => return false
  }
  let url = @channel-gateway.qqofficial_api_base(credentials.environment) + path
  let outcome = qq_post_reply(url, body, tokens.value)
  match outcome {
    CallFailed(message) => {
      if message.contains("401") || message.contains("AccessToken") {
        // token 过期：重新取一次，成功就写回盒子并重试；失败才认输。
        match qq_fetch_token(credentials) {
          Some(fresh) => {
            tokens.value = fresh
            match qq_post_reply(url, body, fresh) {
              CallOk(_) => true
              CallFailed(retry_message) => {
                append_log(
                  app.data_dir,
                  "warn",
                  "channel",
                  "QQ 回复失败（刷新 token 后重试仍失败）：\{retry_message}",
                ) catch {
                  _ => ()
                }
                false
              }
            }
          }
          None => {
            append_log(
              app.data_dir,
              "warn",
              "channel",
              "QQ 回复失败：token 过期且刷新失败：\{message}",
            ) catch {
              _ => ()
            }
            false
          }
        }
      } else {
        append_log(
          app.data_dir,
          "warn",
          "channel",
          "QQ 回复失败：\{message}",
        ) catch {
          _ => ()
        }
        false
      }
    }
    CallOk(_) => true
  }
}

///|
/// 发一次被动回复 POST（token 由调用方决定，便于 401 重试）。
async fn qq_post_reply(
  url : String,
  body : String,
  token : String,
) -> HttpCall noraise {
  let headers : Map[String, String] = Map([
    ("Authorization", "QQBot " + token),
    ("content-type", "application/json"),
  ])
  http_call(@http.RequestMethod::Post, url, headers, body, 30_000) catch {
    _ => HttpCall::CallFailed("请求失败")
  }
}

///|
/// 跑一次 QQ 官方账号：连上、收事件、跑 Agent、回复；断开后退避重连。
pub async fn run_qq_official_account(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
) -> Unit {
  let mut backoff = 3000
  for ;; {
    let credentials = match
      read_qq_credentials(app.data_dir, account.key_ref, account.endpoint) {
      Some(value) => value
      None => {
        append_log(
          app.data_dir,
          "error",
          "channel",
          "账号 \{account.id}：vault 里没有可用的 QQ 凭据（key_ref=\{account.key_ref}）",
        ) catch {
          _ => ()
        }
        return
      }
    }
    let token = match qq_fetch_token(credentials) {
      Some(value) => value
      None => {
        append_log(
          app.data_dir,
          "error",
          "channel",
          "账号 \{account.id}：取 access token 失败，\{backoff}ms 后重试",
        ) catch {
          _ => ()
        }
        @async.sleep(backoff)
        backoff = if backoff * 2 > 60_000 { 60_000 } else { backoff * 2 }
        continue
      }
    }
    let tokens : QqTokenBox = { value: token }
    let gateway = match qq_fetch_gateway(credentials, token) {
      Some(value) => value
      None => {
        append_log(
          app.data_dir,
          "error",
          "channel",
          "账号 \{account.id}：取网关地址失败，\{backoff}ms 后重试",
        ) catch {
          _ => ()
        }
        @async.sleep(backoff)
        backoff = if backoff * 2 > 60_000 { 60_000 } else { backoff * 2 }
        continue
      }
    }
    let opened = @websocket.connect(gateway) catch {
      _ => {
        append_log(
          app.data_dir,
          "error",
          "channel",
          "账号 \{account.id}：WebSocket 连接失败，\{backoff}ms 后重试",
        ) catch {
          _ => ()
        }
        @async.sleep(backoff)
        backoff = if backoff * 2 > 60_000 { 60_000 } else { backoff * 2 }
        continue
      }
    }
    append_log(
      app.data_dir,
      "info",
      "channel",
      "账号 \{account.id}：已连上 QQ 网关",
    ) catch {
      _ => ()
    }
    backoff = 3000
    let link : QqLink = {
      ws: opened,
      seq: None,
      session_id: "",
      interval_ms: 0,
      last_beat_ms: 0.0,
    }
    // 读循环与心跳并发；读循环结束（断线）时整组退出，心跳随之取消。
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => qq_heartbeat(link) catch { _ => () })
      qq_read_loop(app, account, credentials, tokens, link) catch {
        _ => ()
      }
    })
    link.ws.close()
    link.interval_ms = 0
    @async.sleep(backoff)
  }
}

///|
/// 读帧直到连接断开。
async fn qq_read_loop(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
  credentials : QqCredentials,
  tokens : QqTokenBox,
  link : QqLink,
) -> Unit {
  for ;; {
    let message = link.ws.recv() catch { _ => return }
    let text = message.read_all().text() catch { _ => continue }
    if text == "" {
      continue
    }
    let op = @channel-gateway.qqofficial_frame_op(text)
    match @channel-gateway.qqofficial_frame_seq(text) {
      Some(value) => link.seq = Some(value)
      None => ()
    }
    if op == 10 {
      let interval = match @channel-gateway.qqofficial_parse_hello(text) {
        Some(value) => value
        None => 41250
      }
      link.interval_ms = interval
      link.last_beat_ms = @env.now().to_double()
      // C10：有上次的 session_id 与 seq 时走 op 6 续连，补发离线消息；
      // 否则 op 2 重新鉴权。
      let payload = match link.seq {
        Some(seq) if link.session_id != "" =>
          @channel-gateway.qqofficial_resume_payload(
            "QQBot " + tokens.value,
            link.session_id,
            seq,
          )
        _ =>
          @channel-gateway.qqofficial_identify_payload(
            "QQBot " + tokens.value,
            @channel-gateway.QQ_OFFICIAL_INTENTS,
          )
      }
      link.ws.send_text(payload) catch {
        _ => return
      }
      continue
    }
    if op == 0 {
      let kind = @channel-gateway.qqofficial_dispatch_kind(text)
      if kind == "READY" {
        link.session_id = @channel-gateway.qqofficial_ready_session(text)
        append_log(
          app.data_dir,
          "info",
          "channel",
          "账号 \{account.id}：READY（session=\{link.session_id}）",
        ) catch {
          _ => ()
        }
        continue
      }
      if kind == "RESUMED" {
        continue
      }
      qq_handle_dispatch(app, account, credentials, tokens, text) catch {
        _ => ()
      }
      continue
    }
    if op == 7 || op == 9 {
      if op == 9 && text.contains("\"d\":false") {
        link.session_id = ""
        link.seq = None
      }
      return
    }
  }
}

///|
/// 渠道消息 → Agent 跑一轮。返回要回给渠道的文本（失败时回兜底文案）。
///
/// 工具只在**主人私聊**里给（`allow_tools`）：渠道消息来自网络，`shell` /
/// `write_file` 落到陌生人手里就是远程命令执行；群聊更是一群人都在说话。
/// 主人的危险工具仍受审批门约束（`shell` 会被拦成 needs_approval）。
async fn answer_channel_message(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
  peer : String,
  content : String,
  allow_tools : Bool,
  session_id~ : String = "",
  temperature~ : Double? = None,
  approval~ : @agent-engine.ApprovalMode = @agent-engine.Normal,
) -> String {
  append_log(
    app.data_dir,
    "info",
    "channel",
    "账号 \{account.id}：收到 \{peer} 的消息（\{content.length()} 字）",
  )
  // 渠道消息优先用 `/model set` 保存的偏好；未设置时走「第一个上游的第一个模型」：
  // `models.default` 别名可能指向一个上游已下线的模型（实测 ciyuan/ernie-5.1 回 404）。
  let ctx = CommandContext::new(
    app,
    account.id,
    channel_name(account.protocol),
    peer,
    account.agent,
    is_owner=allow_tools,
    allow_tools~,
  )
  let provider = match load_gateway(app.data_dir) {
    Some(config) => effective_model(ctx, config)
    None => ("", "")
  }
  let tools : Map[String, @agent-engine.RegisteredTool] = Map([])
  if allow_tools {
    let warnings : Array[String] = []
    let builtin = build_builtin_tools(app, warnings, agent_id=account.agent) catch {
      _ => Map([])
    }
    for name, tool in builtin {
      tools[name] = tool
    }
  }
  let outcome = send_message(
    app.db,
    app.data_dir,
    account.agent,
    peer,
    content,
    tools~,
    channel=channel_name(account.protocol),
    mode_name="companion",
    provider=provider.0,
    model=provider.1,
    session=session_id,
    temperature~,
    approval~,
  ) catch {
    _ => {
      append_log(
        app.data_dir,
        "error",
        "channel",
        "账号 \{account.id}：Agent 失败，回兜底文案",
      )
      return "这会儿有点卡住了，稍等再发一次好吗？"
    }
  }
  if outcome.content == "" {
    "（没生成出回复）"
  } else {
    outcome.content
  }
}

///|
/// 群消息的说话人前缀：群会话是多人共用的历史，把发言人和内容绑在一起，
/// Agent 才知道「谁说了什么」。
fn group_speaker_text(
  nickname : String,
  user_id : String,
  content : String,
) -> String {
  let who = if nickname == "" {
    user_id
  } else {
    nickname + "（" + user_id + "）"
  }
  "[群成员 " + who + "] " + content
}

///|
/// 事件里有没有 @（Milky / OneBot 的群消息只有 @ 才触发回复）。
fn event_mentions(event : @channel-gateway.MessageEvent) -> Bool {
  for segment in event.segments() {
    match segment {
      @channel-gateway.At(_) => return true
      _ => ()
    }
  }
  false
}

///|
/// 记录群成员档案（渠道 + 群 + 平台用户 id；不跨群合并）。
fn record_group_member(
  app : ConsoleApp,
  channel : String,
  group_id : String,
  user_id : String,
  nickname : String,
) -> Unit {
  @channel-gateway.IdentityRegistry::new(app.db).upsert_group_member(
    channel,
    group_id,
    user_id,
    nickname~,
  ) catch {
    _ => ()
  }
}

///|
/// 处理一条 QQ 官方 dispatch：私聊按主人 / 陌生人分流，群聊按被动回复处理 @。
///
/// 群会话用独立 key（`group:<group_openid>`），群里永远不放开主人工具权限；
/// 回复必须带 `msg_id`（被动回复），不走主动消息。
pub async fn qq_handle_dispatch(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
  credentials : QqCredentials,
  tokens : QqTokenBox,
  text : String,
) -> Unit {
  let event = match @channel-gateway.qqofficial_parse_event(text, account.id) {
    Some(value) => value
    None => return
  }
  append_log(
    app.data_dir,
    "info",
    "channel",
    "账号 \{account.id}：收到 QQ 事件",
  ) catch {
    _ => ()
  }
  // 必须用原始 content 判断命令：群聊的发言人前缀会破坏开头的 `/`。
  let content = event.text()
  let sender_id = event.sender().user_id
  if sender_id == "" || content == "" {
    return
  }
  let scene = event.scene()
  let is_group = scene is @channel-gateway.MessageScene::Group
  let group_id = match event.group_id {
    Some(value) => value
    None => ""
  }
  if is_group && group_id == "" {
    return
  }
  let is_owner = if is_group {
    false
  } else {
    qq_is_owner(app, account.id, sender_id) catch {
      _ => false
    }
  }
  let peer = if is_group {
    "group:" + group_id
  } else if is_owner {
    sender_id
  } else {
    "guest:" + sender_id
  }
  if is_group {
    record_group_member(
      app,
      "qq-official",
      group_id,
      sender_id,
      event.sender().nickname,
    )
  }
  let target = if is_group { group_id } else { sender_id }
  let ctx = CommandContext::new(
    app,
    account.id,
    channel_name(account.protocol),
    peer,
    account.agent,
    is_owner~,
    allow_tools=is_owner,
  )
  if is_slash_command(content) {
    let reply = execute_slash_command(ctx, content)
    let _sent = qq_send_passive(
      app,
      credentials,
      tokens,
      scene,
      target,
      event.id(),
      reply,
    )
    return
  }
  let prompt = if is_group {
    group_speaker_text(event.sender().nickname, sender_id, content)
  } else {
    content
  }
  let reply = answer_channel_message(
    app,
    account,
    peer,
    prompt,
    is_owner,
    session_id=effective_session_id(ctx),
    temperature=effective_temperature(ctx),
    approval=effective_approval_mode(ctx),
  )
  ignore(
    qq_send_passive(app, credentials, tokens, scene, target, event.id(), reply),
  )
}

///|
/// 渠道名（会话归属）：协议名即渠道名。
pub fn channel_name(protocol : String) -> String {
  if protocol == "" {
    "web"
  } else {
    protocol
  }
}

///|
/// 判定某渠道的这条私聊是不是主人：`identities` 里有 owner 绑定就用它，
/// 没有就把第一个说话的人记成 owner（单人机器人，TOFU）。
///
/// 陌生人仍然会得到回复，但会话用 `guest:<user_id>` 前缀隔离——
/// 这是「私聊内容绝不串味」那条纪律的最小实现。
/// 群消息不查也不写主人表（群里谁都能说话，主人口径只适用于私聊）。
pub async fn channel_is_owner(
  app : ConsoleApp,
  channel : String,
  account_id : String,
  user_id : String,
) -> Bool {
  let safe_channel = channel.replace_all(old="'", new="''")
  let rows = app.db.query_rows(
    "SELECT platform_user_id, owner FROM identities WHERE channel = '" +
    safe_channel +
    "' ORDER BY owner DESC, id ASC LIMIT 10",
  ) catch {
    _ => []
  }
  let mut recorded_owner = ""
  for row in rows {
    if row.get_int(1) != 0L {
      recorded_owner = row.get_text(0)
    }
  }
  if recorded_owner != "" {
    return recorded_owner == user_id
  }
  // 注意 `identities` 的真实列：id / channel / platform_user_id / owner / created_at。
  // 没有 updated_at，`id` 也没有默认值——漏了 id 时这条 INSERT 会静默失败，
  // 表现就是「每次都 TOFU、每次都说首次私聊」（实测踩过）。
  let safe = user_id.replace_all(old="'", new="''")
  app.db.exec(
    "INSERT OR REPLACE INTO identities (id, channel, platform_user_id, owner, created_at) VALUES ('" +
    safe_channel +
    ":" +
    safe +
    "', '" +
    safe_channel +
    "', '" +
    safe +
    "', 1, " +
    @env.now().to_string() +
    ")",
  ) catch {
    _ => ()
  }
  append_log(
    app.data_dir,
    "warn",
    "channel",
    "账号 \{account_id}：渠道 \{channel} 首次私聊把 \{user_id} 记为主人（TOFU）",
  )
  true
}

///|
/// QQ 官方渠道的主人判定（保持旧签名，内部走通用实现）。
pub async fn qq_is_owner(
  app : ConsoleApp,
  account_id : String,
  openid : String,
) -> Bool {
  channel_is_owner(app, "qq-official", account_id, openid)
}

///|
/// Milky 的 access_token：`key_ref` 既可以是纯 token，也可以是一段
/// `{"access_token": "..."}` JSON（和 QQ 官方凭据的打包方式一致）。
async fn milky_access_token(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
) -> String {
  guard account.key_ref != "" else { return "" }
  let raw = lookup_api_key(app.data_dir, account.key_ref) catch { _ => "" }
  if raw == "" {
    return ""
  }
  let parsed = @json.parse(raw) catch { _ => return raw }
  match parsed {
    Object(fields) =>
      match fields.get("access_token") {
        Some(String(value)) if value != "" => value
        _ =>
          match fields.get("token") {
            Some(String(value)) => value
            _ => raw
          }
      }
    _ => raw
  }
}

///|
/// Milky 的 endpoint 通常是 `ws://host:port`：事件走 `{endpoint}/event`，
/// HTTP API 走 `http://host:port/api/<action>`。这里把 ws 前缀换回 http。
fn milky_http_base(endpoint : String) -> String {
  if endpoint.has_prefix("ws://") {
    "http://" + endpoint[5:].to_owned()
  } else if endpoint.has_prefix("wss://") {
    "https://" + endpoint[6:].to_owned()
  } else {
    endpoint
  }
}

///|
/// 处理一条 Milky 事件：群消息只在 @ 时响应，私聊按主人 / 陌生人分流。
async fn milky_handle_event(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
  client : @milky-sdk.MilkyClient,
  payload : Json,
) -> Unit {
  let text = payload.stringify()
  let event = match @channel-gateway.milky_parse_event(text, account.id) {
    Some(value) => value
    None => {
      // 非消息事件（好友请求 / 群通知等）按协议正常忽略；
      // message_receive 解析失败要留下痕迹，不能静默丢。
      let kind = match payload {
        Object(fields) => json_text(fields, "event_type")
        _ => ""
      }
      if kind == "message_receive" {
        append_log(
          app.data_dir,
          "warn",
          "channel",
          "账号 \{account.id}：无法解析的 Milky 消息事件（\{text.length()} 字节）",
        )
      }
      return
    }
  }
  let content = event.text()
  let sender_id = event.sender().user_id
  if sender_id == "" || content == "" {
    return
  }
  let scene = event.scene()
  let is_group = scene is @channel-gateway.MessageScene::Group
  let group_id = match event.group_id {
    Some(value) => value
    None => ""
  }
  if is_group && group_id == "" {
    return
  }
  if is_group && !event_mentions(event) {
    // 群触发策略归插件；运行时只在被 @ 时响应，避免对每条群消息刷屏。
    append_log(
      app.data_dir,
      "info",
      "channel",
      "账号 \{account.id}：群 \{group_id} 消息未 @ 机器人，忽略",
    )
    return
  }
  let is_owner = if is_group {
    false
  } else {
    channel_is_owner(app, "milky", account.id, sender_id) catch {
      _ => false
    }
  }
  let peer = if is_group {
    "group:" + group_id
  } else if is_owner {
    sender_id
  } else {
    "guest:" + sender_id
  }
  if is_group {
    record_group_member(
      app,
      "milky",
      group_id,
      sender_id,
      event.sender().nickname,
    )
  }
  let prompt = if is_group {
    group_speaker_text(event.sender().nickname, sender_id, content)
  } else {
    content
  }
  let reply = answer_channel_message(app, account, peer, prompt, is_owner)
  match scene {
    @channel-gateway.MessageScene::Private => {
      let sent = Some(
        client.send_private_message(sender_id, [
          @milky-sdk.OutgoingSegment::Text(reply),
        ]),
      ) catch {
        _ => None
      }
      if sent is None {
        append_log(
          app.data_dir,
          "warn",
          "channel",
          "账号 \{account.id}：Milky 私聊回复失败（\{sender_id}）",
        )
      }
    }
    @channel-gateway.MessageScene::Group => {
      let sent = Some(
        client.send_group_message(group_id, [
          @milky-sdk.OutgoingSegment::Text(reply),
        ]),
      ) catch {
        _ => None
      }
      if sent is None {
        append_log(
          app.data_dir,
          "warn",
          "channel",
          "账号 \{account.id}：Milky 群回复失败（群 \{group_id}）",
        )
      }
    }
  }
}

///|
/// 跑一个 Milky 账号：事件流 → 统一模型 → Agent → HTTP API 回复。
///
/// 断线按退避重连（1s → 2s … 上限 60s）。
pub async fn run_milky_account(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
) -> Unit {
  let token = milky_access_token(app, account)
  let client = @milky-sdk.MilkyClient::new(
    milky_http_base(account.endpoint),
    access_token=token,
  )
  let mut backoff = 1000
  for ;; {
    append_log(
      app.data_dir,
      "info",
      "channel",
      "账号 \{account.id}：连接 Milky 事件流（agent \{account.agent}）",
    )
    client.events_ws(async fn(payload) {
      milky_handle_event(app, account, client, payload)
    }) catch {
      _ => ()
    }
    append_log(
      app.data_dir,
      "warn",
      "channel",
      "账号 \{account.id}：Milky 事件流断开，\{backoff}ms 后重连",
    )
    @async.sleep(backoff)
    backoff = if backoff * 2 > 60_000 { 60_000 } else { backoff * 2 }
  }
}

///|
/// 处理一条 OneBot 11 事件：群消息只在 @ 时响应，私聊按主人 / 陌生人分流；
/// 回复用同一个 WebSocket 连接发动作帧（`{action, params}`）。
async fn onebot11_handle_event(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
  ws : @websocket.Conn,
  event : @channel-gateway.MessageEvent,
) -> Unit {
  let content = event.text()
  let sender_id = event.sender().user_id
  if sender_id == "" || content == "" {
    return
  }
  let scene = event.scene()
  let is_group = scene is @channel-gateway.MessageScene::Group
  let group_id = match event.group_id {
    Some(value) => value
    None => ""
  }
  if is_group && group_id == "" {
    return
  }
  if is_group && !event_mentions(event) {
    append_log(
      app.data_dir,
      "info",
      "channel",
      "账号 \{account.id}：群 \{group_id} 消息未 @ 机器人，忽略",
    )
    return
  }
  let is_owner = if is_group {
    false
  } else {
    channel_is_owner(app, "onebot11", account.id, sender_id) catch {
      _ => false
    }
  }
  let peer = if is_group {
    "group:" + group_id
  } else if is_owner {
    sender_id
  } else {
    "guest:" + sender_id
  }
  if is_group {
    record_group_member(
      app,
      "onebot11",
      group_id,
      sender_id,
      event.sender().nickname,
    )
  }
  let prompt = if is_group {
    group_speaker_text(event.sender().nickname, sender_id, content)
  } else {
    content
  }
  let reply = answer_channel_message(app, account, peer, prompt, is_owner)
  let target = if is_group { group_id } else { sender_id }
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(scene, target, [
      @channel-gateway.Quote(event.id()),
      @channel-gateway.Text(reply),
    ]),
  )
  let frame = @channel-gateway.onebot11_encode_action(action) catch {
    _ => return
  }
  ws.send_text(frame.stringify()) catch {
    _ =>
      append_log(
        app.data_dir,
        "warn",
        "channel",
        "账号 \{account.id}：OneBot 11 回复发送失败",
      )
  }
}

///|
/// 跑一个 OneBot 11 账号：连 WebSocket → 收事件 → Agent → 回复动作帧。
///
/// 断线按退避重连（1s → 2s … 上限 60s）。
pub async fn run_onebot11_account(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
) -> Unit {
  let mut backoff = 1000
  for ;; {
    let ws = @websocket.connect(account.endpoint) catch {
      _ => {
        append_log(
          app.data_dir,
          "warn",
          "channel",
          "账号 \{account.id}：OneBot 11 连接失败，\{backoff}ms 后重试",
        )
        @async.sleep(backoff)
        backoff = if backoff * 2 > 60_000 { 60_000 } else { backoff * 2 }
        continue
      }
    }
    append_log(
      app.data_dir,
      "info",
      "channel",
      "账号 \{account.id}：已连上 OneBot 11（agent \{account.agent}）",
    )
    backoff = 1000
    for ;; {
      let message = ws.recv() catch { _ => break }
      let text = message.read_all().text() catch { _ => continue }
      if text == "" {
        continue
      }
      let event = @channel-gateway.onebot11_parse_event(text, account.id)
      match event {
        Some(value) => onebot11_handle_event(app, account, ws, value)
        None => {
          // 动作回执（status / retcode / echo）没有 post_type，按正常忽略；
          // 带 post_type 却解析不了才是真解析失败，记一条日志。
          let parsed = @json.parse(text) catch { _ => Json::null() }
          let is_event = match parsed {
            Object(fields) =>
              match fields.get("post_type") {
                Some(_) => true
                None => false
              }
            _ => false
          }
          if is_event {
            append_log(
              app.data_dir,
              "warn",
              "channel",
              "账号 \{account.id}：无法解析的 OneBot 11 事件（\{text.length()} 字节）",
            )
          }
        }
      }
    }
    ws.close()
    append_log(
      app.data_dir,
      "warn",
      "channel",
      "账号 \{account.id}：OneBot 11 连接断开，\{backoff}ms 后重连",
    )
    @async.sleep(backoff)
    backoff = if backoff * 2 > 60_000 { 60_000 } else { backoff * 2 }
  }
}

///|
/// 启动所有启用的渠道账号（每个账号一个常驻协程）。
///
/// 按 `protocol` 分派到 QQ 官方 / Milky / OneBot 11 运行时；未知协议记一条
/// 日志（不静默丢账号）。这个函数**不返回**：它把账号连接挂在同一个
/// task group 里，然后自己长睡，直到进程退出。控制台启动时把它和 HTTP
/// accept 循环并列跑。
pub async fn run_channels(app : ConsoleApp) -> Unit {
  let registry = @channel-gateway.AccountRegistry::new(app.db)
  let accounts = registry.list() catch { _ => [] }
  let runnable : Array[@channel-gateway.ChannelAccount] = []
  for account in accounts {
    if !account.enabled {
      continue
    }
    match account.protocol {
      "qq-official" | "milky" | "onebot11" => runnable.push(account)
      _ =>
        append_log(
          app.data_dir,
          "info",
          "channel",
          "跳过账号 \{account.id}：协议 \{account.protocol} 还没接运行时",
        )
    }
  }
  if runnable.length() == 0 {
    append_log(app.data_dir, "info", "channel", "没有启用的渠道账号")
    return
  }
  @async.with_task_group(group => {
    for account in runnable {
      append_log(
        app.data_dir,
        "info",
        "channel",
        "启动渠道账号 \{account.id}（\{account.protocol} → agent \{account.agent}）",
      )
      group.spawn_bg(no_wait=true, () => {
        match account.protocol {
          "qq-official" => run_qq_official_account(app, account)
          "milky" => run_milky_account(app, account)
          "onebot11" => run_onebot11_account(app, account)
          _ => ()
        }
      })
    }
    // 长睡：让 task group 不退出，子协程才能一直活着。
    for ;; {
      @async.sleep(3_600_000)
    }
  })
}

///|
/// 挑一条能用的上游 + 模型：优先 `models.default` 别名里第一个真实存在的
/// 候选（`provider` 与 `model` 都在配置中）；没有可用别名时回退到第一个
/// 有模型的 provider 的第一项。
pub fn pick_default_model(
  config : @llm-gateway.GatewayConfig,
) -> (String, String) {
  for entry in config.aliases {
    if entry.alias_name == "default" {
      for candidate in entry.candidates {
        let (provider_name, model_name) = candidate
        for item in config.providers {
          if item.name == provider_name && item.models.contains(model_name) {
            return (provider_name, model_name)
          }
        }
      }
    }
  }
  for item in config.providers {
    if item.models.length() > 0 {
      return (item.name, item.models[0])
    }
  }
  ("", "")
}
