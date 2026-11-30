///|
test "onebot11：群消息数组解析" {
  let payload =
    #|{"post_type":"message","message_type":"group","group_id":20001,"user_id":10001,"message_id":9001,"time":1700000000,"sender":{"user_id":10001,"nickname":"小明"},"message":[{"type":"text","data":{"text":"你好"}},{"type":"image","data":{"url":"https://example.com/a.png","file":"a.png"}},{"type":"face","data":{"id":"178"}},{"type":"at","data":{"qq":"10002"}},{"type":"reply","data":{"id":"9000"}}]}
  let event = @channel-gateway.onebot11_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "group")
      assert_eq(value.group_id, Some("20001"))
      assert_eq(value.sender.nickname, "小明")
      assert_eq(value.segments.length(), 5)
      assert_eq(value.text(), "你好")
      assert_eq(value.timestamp_ms, 1700000000000.0)
    }
    None => fail("应为消息事件")
  }
}

///|
test "onebot11：私聊纯文本 + 非消息事件忽略" {
  let payload =
    #|{"post_type":"message","message_type":"private","user_id":10001,"message_id":9002,"sender":{"nickname":"小红"},"message":"早上好"}
  let event = @channel-gateway.onebot11_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "private")
      assert_eq(value.text(), "早上好")
    }
    None => fail("应为消息事件")
  }
  let heartbeat =
    #|{"post_type":"meta_event","meta_event_type":"heartbeat"}
  assert_true(@channel-gateway.onebot11_parse_event(heartbeat, "acc-1") is None)
}

///|
test "onebot11：发送动作编码" {
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(@channel-gateway.Group, "20001", [
      @channel-gateway.Text("hi"),
      @channel-gateway.Image("https://x/a.png", ""),
    ]),
  )
  let json = @channel-gateway.onebot11_encode_action(action) catch {
    _ => fail("编码失败")
  }
  assert_true(json.stringify().contains("send_group_msg"))
  assert_true(json.stringify().contains("20001"))
}
