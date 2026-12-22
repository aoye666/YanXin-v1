// ── milky-bridge：Milky（Yogurt）↔ 研心 OneBot v11 的纯 MoonBit 桥 ─────
//
// 研心的 `ctx.onebot` 是反向 WS 服务端；本进程扮演 OneBot 客户端连研心，
// 同时作为 Milky 客户端连 Yogurt：
//
//   Yogurt（Milky HTTP/WS）──► 本进程 ──► 研心 OneBot WS
//        ▲                                  │
//        └────────── 研心动作 ◄──────────────┘
//
// 环境变量：
//   MILKY_URL / MILKY_ACCESS_TOKEN / MILKY_SELF_ID / OWNER_QQ
//   YANXIN_ONEBOT_URL / YANXIN_ONEBOT_TOKEN

///|
fn env_or(name : String, fallback : String) -> String {
  match @env.get_env_var(name) {
    Some(value) => value
    None => fallback
  }
}

///|
fn obj(pairs : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for pair in pairs {
    map[pair.0] = pair.1
  }
  Json::object(map)
}

///|
async fn onebot_reply(
  ws : @websocket.Conn,
  echo : Json,
  ok : Bool,
  data : Json,
) -> Unit {
  let frame = obj([
    ("status", Json::string(if ok { "ok" } else { "failed" })),
    ("retcode", Json::number(if ok { 0.0 } else { 100.0 })),
    ("data", data),
    ("echo", echo),
  ])
  ws.send_text(frame.stringify()) catch {
    _ => ()
  }
}

///|
async fn read_text(message : @websocket.Message) -> String {
  message.read_all().text() catch {
    _ => ""
  }
}

///|
/// 处理一条研心 OneBot 动作帧，返回响应 data；失败抛 MilkyError。
async fn handle_action(
  client : @milky-sdk.MilkyClient,
  self_id : String,
  action : String,
  params : Json,
) -> Json raise @milky-sdk.MilkyError {
  match action {
    "get_login_info" =>
      obj([
        ("user_id", Json::string(self_id)),
        ("nickname", Json::string("小研")),
      ])
    "get_status" =>
      obj([("online", Json::boolean(true)), ("good", Json::boolean(true))])
    "get_version_info" =>
      obj([
        ("app_name", Json::string("yanxin-milky")),
        ("app_version", Json::string("0.1.0")),
        ("protocol_version", Json::string("v11")),
      ])
    "can_send_image" | "can_send_record" => obj([("yes", Json::boolean(true))])
    "send_private_msg" => {
      let user_id = @milky-sdk.json_str(params, "user_id")
      let message = @milky-sdk.json_obj(params, "message")
      let segments = @milky-sdk.outgoing_from_onebot(message)
      let result = client.send_private_message(user_id, segments)
      obj([("message_id", Json::string(result.message_seq))])
    }
    "send_group_msg" => {
      let group_id = @milky-sdk.json_str(params, "group_id")
      let message = @milky-sdk.json_obj(params, "message")
      let segments = @milky-sdk.outgoing_from_onebot(message)
      let result = client.send_group_message(group_id, segments)
      obj([("message_id", Json::string(result.message_seq))])
    }
    "recall_private_msg" => {
      let user_id = @milky-sdk.json_str(params, "user_id")
      let message_seq = @milky-sdk.json_str(params, "message_id")
      client.recall_private_message(user_id, message_seq)
      Json::null()
    }
    "recall_group_msg" => {
      let group_id = @milky-sdk.json_str(params, "group_id")
      let message_seq = @milky-sdk.json_str(params, "message_id")
      client.recall_group_message(group_id, message_seq)
      Json::null()
    }
    "get_group_list" => {
      let groups = client.get_group_list()
      let out : Array[Json] = []
      for group in groups {
        out.push(
          obj([
            ("group_id", Json::string(group.group_id)),
            ("group_name", Json::string(group.group_name)),
            ("member_count", Json::number(group.member_count.to_double())),
            (
              "max_member_count",
              Json::number(group.max_member_count.to_double()),
            ),
          ]),
        )
      }
      Json::array(out)
    }
    "get_friend_list" => {
      let friends = client.get_friend_list()
      let out : Array[Json] = []
      for friend in friends {
        out.push(
          obj([
            ("user_id", Json::string(friend.user_id)),
            ("nickname", Json::string(friend.nickname)),
          ]),
        )
      }
      Json::array(out)
    }
    _ =>
      raise @milky-sdk.MilkyApiError(
        retcode=-404L,
        message="不支持的 OneBot 动作：" + action,
      )
  }
}

///|
/// 读研心 OneBot 动作帧。
async fn onebot_loop(
  ws : @websocket.Conn,
  client : @milky-sdk.MilkyClient,
  self_id : String,
) -> Unit {
  for ;; {
    let message = ws.recv() catch { _ => break }
    let text = read_text(message)
    if text == "" {
      continue
    }
    let frame = @json.parse(text) catch { _ => continue }
    let action = @milky-sdk.json_str(frame, "action")
    if action == "" {
      continue
    }
    let params = @milky-sdk.json_obj(frame, "params")
    let echo = @milky-sdk.json_obj(frame, "echo")
    let result = handle_action(client, self_id, action, params) catch {
      error => {
        onebot_reply(ws, echo, false, Json::null())
        continue
      }
    }
    onebot_reply(ws, echo, true, result)
  }
}

///|

///|
async fn milky_event_loop(
  onebot_ws : @websocket.Conn,
  client : @milky-sdk.MilkyClient,
  self_id : String,
  owner_qq : String,
) -> Unit {
  for ;; {
    client.events_ws(async fn(payload) {
      match @milky-sdk.MilkyEvent::parse(payload) {
        Some(event) => {
          eprintln("milky-bridge: 收到事件 " + event.event_type.to_string())
          match @milky-sdk.to_onebot_event(event, self_id, owner_qq) {
            Some(onebot) => {
              eprintln("milky-bridge: → 研心 " + onebot.stringify())
              onebot_ws.send_text(onebot.stringify()) catch {
                _ => ()
              }
            }
            None =>
              eprintln(
                "milky-bridge: 事件未转成 OneBot（非消息或自己发的）",
              )
          }
        }
        None => eprintln("milky-bridge: 未知事件负载")
      }
    }) catch {
      _ => ()
    }
    @async.sleep(3000)
  }
}

///|
async fn run() -> Unit {
  let milky_url = env_or("MILKY_URL", "http://127.0.0.1:3000")
  let milky_token = env_or("MILKY_ACCESS_TOKEN", "")
  let owner_qq = env_or("OWNER_QQ", "")
  let onebot_url = env_or("YANXIN_ONEBOT_URL", "ws://127.0.0.1:8080/onebot/v11")
  let onebot_token = env_or("YANXIN_ONEBOT_TOKEN", "")
  let client = @milky-sdk.MilkyClient::new(milky_url, access_token=milky_token)
  let mut self_id = env_or("MILKY_SELF_ID", "")
  for ;; {
    if self_id == "" {
      let info = client.get_login_info() catch {
        _ => {
          eprintln("milky-bridge: get_login_info 失败，3s 后重试")
          @async.sleep(3000)
          continue
        }
      }
      self_id = info.uin
      eprintln("milky-bridge: Milky 账号 " + self_id + " -> " + milky_url)
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("x-self-id")] = self_id
    headers[@http.CaseInsensitiveString("x-client-role")] = "Universal"
    if onebot_token != "" {
      headers[@http.CaseInsensitiveString("authorization")] = "Bearer " +
        onebot_token
    }
    let onebot_ws = @websocket.connect(onebot_url, headers~) catch {
      _ => {
        eprintln("milky-bridge: 研心 OneBot 连接失败，3s 后重试")
        @async.sleep(3000)
        continue
      }
    }
    eprintln("milky-bridge: 研心 OneBot 已连接 " + onebot_url)
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        milky_event_loop(onebot_ws, client, self_id, owner_qq)
      })
      onebot_loop(onebot_ws, client, self_id)
    })
    onebot_ws.close()
    eprintln("milky-bridge: 研心 OneBot 断开，3s 后重连")
    @async.sleep(3000)
  }
}

///|
async fn main {
  run() catch {
    error => eprintln("milky-bridge 异常退出")
  }
}
