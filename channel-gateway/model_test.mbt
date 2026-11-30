///|
test "model：消息事件 JSON 往返" {
  let event = @channel-gateway.MessageEvent::new(
    "msg-1",
    "milky",
    "acc-1",
    @channel-gateway.Group,
    @channel-gateway.Sender::new("10001", nickname="小明"),
    [
      @channel-gateway.Text("你好"),
      @channel-gateway.Image("https://example.com/a.png", "res-1"),
      @channel-gateway.At("10002"),
      @channel-gateway.Quote("msg-0"),
    ],
    timestamp_ms=1700000000000.0,
    group_id=Some("20001"),
  )
  let json = event.to_json()
  let restored = @channel-gateway.MessageEvent::from_json(json) catch {
    _ => fail("反序列化失败")
  }
  assert_eq(restored.id, "msg-1")
  assert_eq(restored.scene.to_string(), "group")
  assert_eq(restored.group_id, Some("20001"))
  assert_eq(restored.segments.length(), 4)
  assert_eq(restored.text(), "你好")
}

///|
test "model：动作 JSON 往返" {
  let action = @channel-gateway.SendMessage(
    @channel-gateway.SendMessageAction::new(
      @channel-gateway.Private,
      "10001",
      [@channel-gateway.Text("hi")],
      reply_to="m-1",
    ),
  )
  let restored = @channel-gateway.BotAction::from_json(action.to_json()) catch {
    _ => fail("反序列化失败")
  }
  assert_eq(restored.kind(), "send_message")
  match restored {
    SendMessage(send) => {
      assert_eq(send.target_id, "10001")
      assert_eq(send.reply_to, "m-1")
    }
    _ => fail("动作类型错误")
  }
}

///|
test "capability：三渠道矩阵" {
  let milky = @channel-gateway.CapabilityMatrix::milky()
  assert_eq(milky.level_of("group_admin").to_string(), "supported")
  let qq = @channel-gateway.CapabilityMatrix::for_channel("qq-official")
  assert_eq(qq.level_of("group_admin").to_string(), "unsupported")
  assert_eq(qq.level_of("image").to_string(), "supported")
  let onebot = @channel-gateway.CapabilityMatrix::for_channel("onebot11")
  assert_eq(onebot.level_of("quote").to_string(), "supported")
  assert_eq(onebot.level_of("nope").to_string(), "unsupported")
}
