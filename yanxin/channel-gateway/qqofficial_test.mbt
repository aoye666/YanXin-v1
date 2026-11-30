///|
test "qqofficial：C2C 消息解析（文本 + 图片附件）" {
  let payload =
    #|{"t":"C2C_MESSAGE_CREATE","d":{"id":"msg-1","content":"看这个","author":{"user_openid":"openid-1"},"attachments":[{"content_type":"image/png","url":"//multimedia.example.com/a.png"}]}}
  let event = @channel-gateway.qqofficial_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "private")
      assert_eq(value.sender.user_id, "openid-1")
      assert_eq(value.segments.length(), 2)
      assert_eq(value.text(), "看这个")
    }
    None => fail("应为消息事件")
  }
}

///|
test "qqofficial：群 @ 消息解析 + 非目标事件忽略" {
  let payload =
    #|{"t":"GROUP_AT_MESSAGE_CREATE","d":{"id":"msg-2","content":"群消息","group_openid":"group-1","author":{"member_openid":"member-1"}}}
  let event = @channel-gateway.qqofficial_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "group")
      assert_eq(value.group_id, Some("group-1"))
      assert_eq(value.sender.user_id, "member-1")
    }
    None => fail("应为消息事件")
  }
  let other =
    #|{"t":"READY","d":{}}
  assert_true(@channel-gateway.qqofficial_parse_event(other, "acc-1") is None)
}

///|
test "qqofficial：发送动作编码" {
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(
      @channel-gateway.Private,
      "openid-1",
      [@channel-gateway.Text("hi")],
      reply_to="msg-1",
    ),
  )
  let json = @channel-gateway.qqofficial_encode_action(action) catch {
    _ => fail("编码失败")
  }
  assert_true(json.stringify().contains("/v2/users/openid-1/messages"))
  assert_true(json.stringify().contains("msg-1"))
}
