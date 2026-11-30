///|
/// 集成链路（不起网络）：Milky 原始事件 → 统一模型 → 回复动作 → Milky 请求体。
test "集成：milky 群消息 → 统一模型 → 回复编码" {
  let payload =
    #|{"event_type":"message_receive","data":{"message_scene":"group","peer_id":20001,"message_seq":23335,"sender_id":10001,"time":1700000002,"segments":[{"type":"text","data":{"text":"帮我看看"}}]}}
  let event = @channel-gateway.milky_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "group")
      let target = match value.group_id {
        Some(group) => group
        None => fail("缺少群号")
      }
      let reply = @channel-gateway.BotAction::SendMessage(
        @channel-gateway.SendMessageAction::new(
          @channel-gateway.Group,
          target,
          [@channel-gateway.Text("收到")],
        ),
      )
      let request = @channel-gateway.encode_action_for("milky", reply.to_json()) catch {
        _ => fail("编码失败")
      }
      let text = request.stringify()
      assert_true(text.contains("send_group_message"))
      assert_true(text.contains("20001"))
      assert_true(text.contains("收到"))
    }
    None => fail("应为消息事件")
  }
}

///|
/// 集成链路：OneBot 11 事件 → 统一模型 → 回复编码。
test "集成：onebot11 私聊消息 → 回复编码" {
  let payload =
    #|{"post_type":"message","message_type":"private","user_id":10001,"message_id":9003,"sender":{"nickname":"小红"},"message":[{"type":"text","data":{"text":"在吗"}}]}
  let event = @channel-gateway.onebot11_parse_event(payload, "acc-1") catch {
    _ => fail("解析失败")
  }
  match event {
    Some(value) => {
      assert_eq(value.scene.to_string(), "private")
      let reply = @channel-gateway.BotAction::SendMessage(
        @channel-gateway.SendMessageAction::new(
          @channel-gateway.Private,
          value.sender.user_id,
          [@channel-gateway.Text("在")],
        ),
      )
      let request = @channel-gateway.encode_action_for(
        "onebot11",
        reply.to_json(),
      ) catch {
        _ => fail("编码失败")
      }
      assert_true(request.stringify().contains("send_private_msg"))
    }
    None => fail("应为消息事件")
  }
}
