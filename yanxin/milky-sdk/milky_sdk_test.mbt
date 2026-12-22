// ── Milky SDK MoonBit 单测 ────────────────────────────────────────────

///|
test "models：好友消息解析 + message2text" {
  let payload =
    #|{"event_type":"message_receive","time":1700000000,"self_id":"3000000001","data":{"message_scene":"friend","peer_id":"2000000001","message_seq":"23333","sender_id":"2000000001","time":1700000000,"segments":[{"type":"text","data":{"text":"在吗"}},{"type":"image","data":{"resource_id":"res-1","temp_url":"https://example.com/a.png"}},{"type":"mention","data":{"user_id":"3000000001"}},{"type":"reply","data":{"message_seq":23330}}],"friend":{"user_id":"2000000001","nickname":"aoye","sex":"male","qid":"","remark":"","category":{"category_id":"0","category_name":"我的好友"}}}}
  let event = MilkyEvent::parse(@json.parse(payload)).unwrap()
  assert_eq(event.event_type.to_string(), "message_receive")
  let message = event.message().unwrap()
  assert_eq(IncomingMessage::scene(message).to_string(), "friend")
  assert_eq(IncomingMessage::sender_id(message), "2000000001")
  assert_eq(IncomingMessage::segments(message).length(), 4)
  assert_eq(
    message2text(IncomingMessage::segments(message)),
    "在吗[image][at:3000000001][reply:23330]",
  )
}

///|
test "models：群消息解析（group/member）" {
  let payload =
    #|{"event_type":"message_receive","data":{"message_scene":"group","peer_id":"3000000003","message_seq":"20001","sender_id":"2000000001","time":1700000001,"segments":[{"type":"face","data":{"face_id":"178"}},{"type":"file","data":{"file_name":"a.txt","file_id":"f-1"}}],"group":{"group_id":"3000000003","group_name":"测试群","member_count":5,"max_member_count":200},"group_member":{"user_id":"2000000001","nickname":"aoye","card":"","role":"owner"}}}
  let event = MilkyEvent::parse(@json.parse(payload)).unwrap()
  let message = event.message().unwrap()
  assert_eq(IncomingMessage::scene(message).to_string(), "group")
  assert_eq(IncomingMessage::peer_id(message), "3000000003")
  assert_eq(
    message2text(IncomingMessage::segments(message)),
    "[face:178][file:a.txt]",
  )
}

///|
test "models：outgoing 段编码" {
  let segments : Array[OutgoingSegment] = [
    OutgoingSegment::Text("hi"),
    OutgoingSegment::Mention("2000000001"),
    OutgoingSegment::Image("https://x/y.png", "", Normal),
  ]
  let text = outgoing_segments_to_json(segments).stringify()
  assert_true(text.contains("\"text\""))
  assert_true(text.contains("\"mention\""))
  assert_true(text.contains("https://x/y.png"))
}

///|
test "events：http → ws URL 与 token" {
  assert_eq(
    event_ws_url("http://127.0.0.1:3000", "tok"),
    "ws://127.0.0.1:3000/event?access_token=tok",
  )
  assert_eq(event_ws_url("https://x.example/", ""), "wss://x.example/event")
}

///|
/// 起一个只应答一次的假 Milky server。
async fn start_fake_milky(
  group : @async.TaskGroup[Unit],
  status : Int32,
  body : String,
) -> Int32 {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  group.spawn_bg(() => {
    let (conn, _) = server.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let _request = sc.read_request() catch { _ => return }
    sc.skip_request_body() catch {
      _ => ()
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(status, "OK", extra_headers=headers) catch {
      _ => return
    }
    sc.write(@utf8.encode(body)) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
    server.close()
  })
  port
}

///|
async test "client：get_login_info 真实 HTTP 往返" {
  @async.with_task_group(group => {
    let port = start_fake_milky(
      group,
      200,
      (
        #|{"status":"ok","retcode":0,"data":{"uin":3000000001,"nickname":"小研"}}
      ),
    )
    @async.sleep(80)
    let client = MilkyClient::new("http://127.0.0.1:\{port}")
    let info = client.get_login_info() catch {
      _ => fail("get_login_info 失败")
    }
    assert_eq(info.uin, "3000000001")
    assert_eq(info.nickname, "小研")
  })
}

///|
async test "client：API 失败时抛 MilkyApiError" {
  @async.with_task_group(group => {
    let port = start_fake_milky(
      group,
      200,
      (
        #|{"status":"failed","retcode":-403,"message":"未处于登录状态"}
      ),
    )
    @async.sleep(80)
    let client = MilkyClient::new("http://127.0.0.1:\{port}")
    let mut caught = false
    let _info = client.get_login_info() catch {
      _ => {
        caught = true
        { uin: "", nickname: "", }
      }
    }
    assert_true(caught)
  })
}

///|
async test "bot：命令分发" {
  let calls : Array[String] = []
  let bot = MilkyBot::new("http://127.0.0.1:1", self_id="3000000001")
  bot.on_command("help", async fn(_event, args) { calls.push(args) })
  let payload =
    #|{"event_type":"message_receive","data":{"message_scene":"friend","peer_id":"2000000001","message_seq":"1","sender_id":"2000000001","time":1,"segments":[{"type":"text","data":{"text":"/help 你好"}}],"friend":{"user_id":"2000000001","nickname":"aoye"}}}
  let event = MilkyEvent::parse(@json.parse(payload)).unwrap()
  bot.dispatch(event) catch {
    _ => fail("dispatch 失败")
  }
  assert_eq(calls.length(), 1)
  assert_eq(calls[0], "你好")
}

///|
test "models：13 种入站消息段全部可解析" {
  let payload =
    #|{"message_scene":"group","peer_id":"3000000003","message_seq":"1","sender_id":"2000000001","time":1,"segments":[{"type":"text","data":{"text":"a"}},{"type":"mention","data":{"user_id":"3000000001"}},{"type":"mention_all","data":{}},{"type":"face","data":{"face_id":"178"}},{"type":"reply","data":{"message_seq":2}},{"type":"image","data":{"resource_id":"r","temp_url":"u","width":1,"height":2,"summary":"s","sub_type":"normal"}},{"type":"record","data":{"resource_id":"r","temp_url":"u","duration":3}},{"type":"video","data":{"resource_id":"r","temp_url":"u","width":1,"height":2,"duration":3}},{"type":"file","data":{"file_id":"f","file_name":"n","file_size":4,"file_hash":"h"}},{"type":"forward","data":{"forward_id":"fw"}},{"type":"market_face","data":{"url":"u"}},{"type":"light_app","data":{"app_name":"app","json_payload":"{}"}},{"type":"xml","data":{"service_id":9,"xml_payload":"<x/>"}}]}
  let message = IncomingMessage::parse(@json.parse(payload))
  assert_eq(IncomingMessage::segments(message).length(), 13)
}

///|
test "models：群通知解析" {
  let payload =
    #|{"type":"join_request","group_id":"3000000003","notification_seq":"7","is_filtered":false,"initiator_id":"2000000001","state":"pending","comment":"hi","operator_id":"2000000002"}
  let notification = parse_group_notification(@json.parse(payload)).unwrap()
  assert_eq(notification.type_string(), "join_request")
  assert_eq(notification.group_id(), "3000000003")
  assert_eq(notification.notification_seq(), "7")
  match notification {
    JoinRequest(value) => assert_eq(value.state.to_string(), "pending")
    _ => fail("应为 join_request")
  }
}

///|
test "onebot：Milky 事件 → OneBot v11 事件" {
  let payload =
    #|{"event_type":"message_receive","time":1700000000,"self_id":"3000000001","data":{"message_scene":"group","peer_id":"3000000003","message_seq":"23333","sender_id":"2000000001","time":1700000000,"segments":[{"type":"text","data":{"text":"hi"}},{"type":"mention","data":{"user_id":"3000000001"}}],"group":{"group_id":"3000000003","group_name":"g"},"group_member":{"user_id":"2000000001","nickname":"aoye"}}}
  let event = MilkyEvent::parse(@json.parse(payload)).unwrap()
  let onebot = to_onebot_event(event, "3000000001", "").unwrap()
  assert_eq(json_str(onebot, "post_type"), "message")
  assert_eq(json_str(onebot, "message_type"), "group")
  assert_eq(json_str(onebot, "group_id"), "3000000003")
  assert_eq(json_str(onebot, "message_id"), "23333")
  assert_eq(json_str(onebot, "raw_message"), "hi@3000000001")
}

///|
test "onebot：OneBot 消息段 → Milky outgoing" {
  let message =
    #|[{"type":"text","data":{"text":"hi"}},{"type":"at","data":{"qq":"2000000001"}},{"type":"image","data":{"file":"https://x/y.png"}}]
  let segments = outgoing_from_onebot(@json.parse(message))
  assert_eq(segments.length(), 3)
  match segments[1] {
    Mention(user_id) => assert_eq(user_id, "2000000001")
    _ => fail("应为 mention")
  }
}

///|
test "models：5 类群通知按 type 分派" {
  let cases : Array[(String, String)] = [
    (
      "join_request",
      (
        #|{"type":"join_request","group_id":"1","notification_seq":"11","is_filtered":false,"initiator_id":"2","state":"pending","comment":"hi"}
      ),
    ),
    (
      "admin_change",
      (
        #|{"type":"admin_change","group_id":"1","notification_seq":"12","target_user_id":"3","is_set":true,"operator_id":"4"}
      ),
    ),
    (
      "kick",
      (
        #|{"type":"kick","group_id":"1","notification_seq":"13","target_user_id":"5","operator_id":"4"}
      ),
    ),
    (
      "quit",
      (
        #|{"type":"quit","group_id":"1","notification_seq":"14","target_user_id":"6"}
      ),
    ),
    (
      "invited_join_request",
      (
        #|{"type":"invited_join_request","group_id":"1","notification_seq":"15","initiator_id":"7","target_user_id":"8","state":"accepted"}
      ),
    ),
  ]
  for entry in cases {
    let notification = parse_group_notification(@json.parse(entry.1)).unwrap()
    assert_eq(notification.type_string(), entry.0)
    assert_eq(notification.group_id(), "1")
  }
  assert_true(
    parse_group_notification(@json.parse("{\"type\":\"nope\"}")) is None,
  )
}

///|
test "models：message2text 13 段格式与 Python 一致" {
  let payload =
    #|{"message_scene":"group","peer_id":"3000000003","message_seq":"1","sender_id":"2000000001","time":1,"segments":[{"type":"text","data":{"text":"a"}},{"type":"mention","data":{"user_id":"3000000001"}},{"type":"mention_all","data":{}},{"type":"face","data":{"face_id":"178"}},{"type":"reply","data":{"message_seq":2}},{"type":"image","data":{"resource_id":"r","temp_url":"u"}},{"type":"record","data":{"resource_id":"r","temp_url":"u"}},{"type":"video","data":{"resource_id":"r","temp_url":"u"}},{"type":"file","data":{"file_id":"f","file_name":"n"}},{"type":"forward","data":{"forward_id":"fw"}},{"type":"market_face","data":{"url":"u"}},{"type":"light_app","data":{"app_name":"app"}},{"type":"xml","data":{"service_id":9,"xml_payload":"<x/>"}}]}
  let message = IncomingMessage::parse(@json.parse(payload))
  assert_eq(
    message2text(IncomingMessage::segments(message)),
    "a[at:3000000001][at:all][face:178][reply:2][image][record][video][file:n][forward][market_face][light_app][xml]",
  )
}

///|
test "models：message2text_with_sender 前缀" {
  let segments : Array[IncomingSegment] = [Text("hi")]
  assert_eq(message2text_with_sender(segments, "小研"), "[小研]: hi")
}

///|
test "models：未知段回落为 [type]" {
  let segment = IncomingSegment::from_json(
    @json.parse("{\"type\":\"weird\",\"data\":{}}"),
  )
  assert_eq(segment_to_text(segment), "[weird]")
}

///|
test "models：事件归类" {
  let make = fn(kind : String) {
    MilkyEvent::parse(
      json_parse("{\"event_type\":\"" + kind + "\",\"data\":{}}"),
    ).unwrap()
  }
  assert_eq(make("message_receive").category().to_string(), "message")
  assert_eq(make("friend_request").category().to_string(), "request")
  assert_eq(make("group_invitation").category().to_string(), "request")
  assert_eq(make("group_nudge").category().to_string(), "notice")
  assert_eq(make("bot_offline").category().to_string(), "notice")
}

///|
async test "bot：on_message 按 scene 过滤" {
  let hits : Array[String] = []
  let bot = MilkyBot::new("http://127.0.0.1:1", self_id="3000000001")
  bot.on_message(
    async fn(event) { hits.push(event.event_type.to_string()) },
    scene="group",
  )
  let friend =
    #|{"event_type":"message_receive","data":{"message_scene":"friend","peer_id":"2000000001","message_seq":"1","sender_id":"2000000001","time":1,"segments":[{"type":"text","data":{"text":"a"}}],"friend":{"user_id":"2000000001","nickname":"aoye"}}}
  let group =
    #|{"event_type":"message_receive","data":{"message_scene":"group","peer_id":"3000000003","message_seq":"2","sender_id":"2000000001","time":2,"segments":[{"type":"text","data":{"text":"b"}}],"group":{"group_id":"3000000003","group_name":"g"},"group_member":{"user_id":"2000000001","nickname":"aoye"}}}
  bot.dispatch(MilkyEvent::parse(@json.parse(friend)).unwrap())
  bot.dispatch(MilkyEvent::parse(@json.parse(group)).unwrap())
  assert_eq(hits.length(), 1)
}

///|
/// 起一个只应答一次的假 server，把「请求路径 + 请求体」记到 `captured`。
async fn capture_once(
  group : @async.TaskGroup[Unit],
  reply_body : String,
  captured : Array[String],
) -> Int32 {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  group.spawn_bg(() => {
    let (conn, _) = server.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let request = sc.read_request() catch { _ => return }
    let body = sc.read_all().text() catch { _ => "" }
    captured.push(request.path.to_string() + "|" + body)
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(200, "OK", extra_headers=headers) catch {
      _ => return
    }
    sc.write(@utf8.encode(reply_body)) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
    server.close()
  })
  port
}

///|
async test "client：send_private_message 的路径与请求体" {
  @async.with_task_group(group => {
    let captured : Array[String] = []
    let port = capture_once(
      group, "{\"status\":\"ok\",\"retcode\":0,\"data\":{\"message_seq\":99,\"time\":1}}",
      captured,
    )
    @async.sleep(80)
    let client = MilkyClient::new("http://127.0.0.1:\{port}")
    let result = client.send_private_message("2000000001", [
      OutgoingSegment::Text("hi"),
      OutgoingSegment::Mention("3000000001"),
    ]) catch {
      _ => fail("send_private_message 失败")
    }
    assert_eq(result.message_seq, "99")
    assert_eq(captured.length(), 1)
    let record = captured[0]
    assert_true(record.contains("/api/send_private_message"))
    assert_true(record.contains("\"user_id\":2000000001"))
    assert_true(record.contains("\"type\":\"mention\""))
  })
}

///|
async test "client：send_group_message 的路径与请求体" {
  @async.with_task_group(group => {
    let captured : Array[String] = []
    let port = capture_once(
      group, "{\"status\":\"ok\",\"retcode\":0,\"data\":{\"message_seq\":7,\"time\":2}}",
      captured,
    )
    @async.sleep(80)
    let client = MilkyClient::new("http://127.0.0.1:\{port}")
    let result = client.send_group_message("3000000003", [
      OutgoingSegment::Text("group hi"),
    ]) catch {
      _ => fail("send_group_message 失败")
    }
    assert_eq(result.message_seq, "7")
    let record = captured[0]
    assert_true(record.contains("/api/send_group_message"))
    assert_true(record.contains("\"group_id\":3000000003"))
    assert_true(record.contains("group hi"))
  })
}

///|
test "models：message2text_event_with_sender 用群名片/备注取名" {
  let friend =
    #|{"event_type":"message_receive","data":{"message_scene":"friend","peer_id":"2000000001","message_seq":"1","sender_id":"2000000001","time":1,"segments":[{"type":"text","data":{"text":"hi"}}],"friend":{"user_id":"2000000001","nickname":"aoye","remark":"主人"}}}
  let event = MilkyEvent::parse(@json.parse(friend)).unwrap()
  assert_eq(message2text_event_with_sender(event), "[主人]: hi")

  let group =
    #|{"event_type":"message_receive","data":{"message_scene":"group","peer_id":"3000000003","message_seq":"2","sender_id":"2000000001","time":2,"segments":[{"type":"text","data":{"text":"yo"}}],"group":{"group_id":"3000000003","group_name":"g"},"group_member":{"user_id":"2000000001","nickname":"aoye","card":"群名片"}}}
  let group_event = MilkyEvent::parse(@json.parse(group)).unwrap()
  assert_eq(message2text_event_with_sender(group_event), "[群名片]: yo")
}
