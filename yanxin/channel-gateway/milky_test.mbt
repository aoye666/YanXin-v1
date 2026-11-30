///|
test "milky：好友消息解析（text + image + mention + reply）" {
  let payload =
    #|{"time":1700000000,"self_id":10000,"event_type":"message_receive","data":{"message_scene":"friend","peer_id":10001,"message_seq":23333,"sender_id":10001,"time":1700000000,"segments":[{"type":"text","data":{"text":"在吗"}},{"type":"image","data":{"resource_id":"res-1","temp_url":"https://example.com/a.png"}},{"type":"mention","data":{"user_id":10000}},{"type":"reply","data":{"message_seq":23330}}]}}
  let event = @channel-gateway.milky_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "private")
      assert_eq(value.id, "23333")
      assert_eq(value.segments.length(), 4)
      assert_eq(value.text(), "在吗")
      assert_eq(value.timestamp_ms, 1700000000000.0)
    }
    None => fail("应为消息事件")
  }
}

///|
test "milky：群消息解析（face + file）" {
  let payload =
    #|{"event_type":"message_receive","data":{"message_scene":"group","peer_id":20001,"message_seq":23334,"sender_id":10001,"time":1700000001,"segments":[{"type":"face","data":{"face_id":"178"}},{"type":"file","data":{"file_name":"a.txt","file_id":"f-1"}}]}}
  let event = @channel-gateway.milky_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "group")
      assert_eq(value.group_id, Some("20001"))
      assert_eq(value.segments.length(), 2)
    }
    None => fail("应为消息事件")
  }
}

///|
test "milky：发送动作编码" {
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(@channel-gateway.Group, "20001", [
      @channel-gateway.Text("hi"),
      @channel-gateway.At("10001"),
    ]),
  )
  let json = @channel-gateway.milky_encode_action(action) catch {
    _ => fail("编码失败")
  }
  assert_true(json.stringify().contains("send_group_message"))
  assert_true(json.stringify().contains("mention"))
}
