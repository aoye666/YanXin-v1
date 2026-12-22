///|
/// 渠道运行时：把 `channel_accounts` 里启用的账号真的连上去。
///
/// 第一版只接 **QQ 官方机器人 WebSocket**（`qq-official`）；
/// Milky / OneBot 11 仍留在 `channel-gateway` 里等各自的协议端。
///
/// 结构照旧研心那套已在生产验证过的实现：
///
/// ```text
/// QQ 网关 wss ──► 本进程（token / gateway / hello / identify / 心跳 / dispatch）
///                    │
///                    └─► agent-engine 跑一轮 → REST 被动回复
/// ```
///
/// 安全边界：**QQ 渠道这一版不给任何工具**（`tools` 传空表）。
/// 渠道消息来自网络，而内置工具里有 `shell` / `write_file`；
/// 先只做纯对话，等身份隔离与审批门在渠道侧补上再放开。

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
/// 发一条被动回复（`POST /v2/users/{openid}/messages`）。
async fn qq_send_reply(
  app : ConsoleApp,
  credentials : QqCredentials,
  token : String,
  openid : String,
  msg_id : String,
  content : String,
) -> Bool noraise {
  let url = @channel-gateway.qqofficial_api_base(credentials.environment) +
    "/v2/users/" +
    openid +
    "/messages"
  let headers : Map[String, String] = Map([
    ("Authorization", "QQBot " + token),
    ("content-type", "application/json"),
  ])
  let body = @channel-gateway.qqofficial_reply_body(content, msg_id, 1)
  let outcome = http_call(@http.RequestMethod::Post, url, headers, body, 30_000) catch {
    _ => HttpCall::CallFailed("请求失败")
  }
  match outcome {
    CallFailed(message) => {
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
    CallOk(_) => true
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
      qq_read_loop(app, account, credentials, token, link) catch {
        _ => ()
      }
    })
    link.ws.close()
    link.session_id = ""
    link.seq = None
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
  token : String,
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
      let payload = @channel-gateway.qqofficial_identify_payload(
        "QQBot " + token,
        @channel-gateway.QQ_OFFICIAL_INTENTS,
      )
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
      qq_handle_dispatch(app, account, credentials, token, text) catch {
        _ => ()
      }
      continue
    }
    if op == 7 || op == 9 {
      return
    }
  }
}

///|
/// 处理一条 dispatch：只认 C2C 私聊，跑一轮 Agent 再被动回复。
async fn qq_handle_dispatch(
  app : ConsoleApp,
  account : @channel-gateway.ChannelAccount,
  credentials : QqCredentials,
  token : String,
  text : String,
) -> Unit {
  let event = match @channel-gateway.qqofficial_parse_event(text, account.id) {
    Some(value) => value
    None => return
  }
  if event.scene() is @channel-gateway.MessageScene::Group {
    append_log(
      app.data_dir,
      "info",
      "channel",
      "账号 \{account.id}：群消息暂不处理",
    ) catch {
      _ => ()
    }
    return
  }
  let openid = event.sender().user_id
  let content = event.text()
  if openid == "" || content == "" {
    return
  }
  let is_owner = qq_is_owner(app, account.id, openid) catch { _ => false }
  let peer = if is_owner { openid } else { "guest:" + openid }
  append_log(
    app.data_dir,
    "info",
    "channel",
    "账号 \{account.id}：收到 \{openid} 的消息（\{content.length()} 字）",
  ) catch {
    _ => ()
  }
  // 渠道消息走「第一个上游的第一个模型」：`models.default` 别名可能指向
  // 一个上游已下线的模型（实测 ciyuan/ernie-5.1 回 404），渠道里不能靠猜。
  let provider = match load_gateway(app.data_dir) {
    Some(config) => pick_default_model(config)
    None => ("", "")
  }
  // 工具只在**主人私聊**里给：渠道消息来自网络，`shell` / `write_file` 落到
  // 陌生人手里就是远程命令执行。陌生人（guest: 会话）一律空工具表。
  // 主人的危险工具仍受审批门约束（`shell` 会被拦成 needs_approval）。
  let tools : Map[String, @agent-engine.RegisteredTool] = Map([])
  if is_owner {
    let warnings : Array[String] = []
    let builtin = build_builtin_tools(app, warnings) catch { _ => Map([]) }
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
    tools=tools,
    channel=channel_name(account.protocol),
    mode_name="companion",
    provider=provider.0,
    model=provider.1,
  ) catch {
    _ => {
      append_log(
        app.data_dir,
        "error",
        "channel",
        "账号 \{account.id}：Agent 失败，回兜底文案",
      ) catch {
        _ => ()
      }
      ignore(
        qq_send_reply(
          app,
          credentials,
          token,
          openid,
          event.id(),
          "这会儿有点卡住了，稍等再发一次好吗？",
        ),
      )
      return
    }
  }
  let reply = if outcome.content == "" {
    "（没生成出回复）"
  } else {
    outcome.content
  }
  ignore(qq_send_reply(app, credentials, token, openid, event.id(), reply))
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
/// 判定这条私聊是不是主人：`identities` 里有 owner 绑定就用它，
/// 没有就把第一个说话的人记成 owner（单人机器人，TOFU）。
///
/// 陌生人仍然会得到回复，但会话用 `guest:<openid>` 前缀隔离——
/// 这是「私聊内容绝不串味」那条纪律的最小实现。
pub async fn qq_is_owner(
  app : ConsoleApp,
  account_id : String,
  openid : String,
) -> Bool {
  let rows = app.db.query_rows(
    "SELECT platform_user_id, owner FROM identities WHERE channel = 'qq-official' ORDER BY owner DESC, id ASC LIMIT 10",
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
    return recorded_owner == openid
  }
  // 注意 `identities` 的真实列：id / channel / platform_user_id / owner / created_at。
  // 没有 updated_at，`id` 也没有默认值——漏了 id 时这条 INSERT 会静默失败，
  // 表现就是「每次都 TOFU、每次都说首次私聊」（实测踩过）。
  let safe = openid.replace_all(old="'", new="''")
  app.db.exec(
    "INSERT OR REPLACE INTO identities (id, channel, platform_user_id, owner, created_at) VALUES ('qq-official:" +
    safe +
    "', 'qq-official', '" +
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
    "账号 \{account_id}：首次私聊把 \{openid} 记为主人（TOFU）",
  ) catch {
    _ => ()
  }
  true
}

///|
/// 启动所有启用的渠道账号（每个账号一个常驻协程）。
///
/// 这个函数**不返回**：它把账号连接挂在同一个 task group 里，然后自己长睡，
/// 直到进程退出。控制台启动时把它和 HTTP accept 循环并列跑。
pub async fn run_channels(app : ConsoleApp) -> Unit {
  let registry = @channel-gateway.AccountRegistry::new(app.db)
  let accounts = registry.list() catch { _ => [] }
  let qq_accounts : Array[@channel-gateway.ChannelAccount] = []
  for account in accounts {
    if !account.enabled {
      continue
    }
    if account.protocol == "qq-official" {
      qq_accounts.push(account)
    } else {
      append_log(
        app.data_dir,
        "info",
        "channel",
        "跳过账号 \{account.id}：协议 \{account.protocol} 还没接运行时",
      ) catch {
        _ => ()
      }
    }
  }
  if qq_accounts.length() == 0 {
    append_log(app.data_dir, "info", "channel", "没有启用的渠道账号") catch {
      _ => ()
    }
    return
  }
  @async.with_task_group(group => {
    for account in qq_accounts {
      append_log(
        app.data_dir,
        "info",
        "channel",
        "启动渠道账号 \{account.id}（qq-official → agent \{account.agent}）",
      ) catch {
        _ => ()
      }
      group.spawn_bg(no_wait=true, () => {
        run_qq_official_account(app, account) catch {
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
/// 挑一条能用的上游 + 模型：第一个有模型的 provider 的第一项。
fn pick_default_model(
  config : @llm-gateway.GatewayConfig,
) -> (String, String) {
  for item in config.providers {
    if item.models.length() > 0 {
      return (item.name, item.models[0])
    }
  }
  ("", "")
}
