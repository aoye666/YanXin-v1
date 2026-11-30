///|
async test "ipc：事件上行到假 core" {
  let path = "/tmp/yanxin-channel-ipc-\{@env.now()}.sock"
  let _ = @fs.remove(path) catch { _ => () }
  let server = @ipc.IpcServer::start(path) catch {
    _ => fail("启动假 core 失败")
  }
  let methods : Array[String] = []
  let received : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.serve_once((method_name, params) => {
        methods.push(method_name)
        received.push(params.stringify())
        Json::object({ "ok": Json::boolean(true) })
      }) catch {
        _ => ()
      }
    })
    let bridge = @channel-gateway.CoreBridge::connect(path) catch {
      _ => fail("连接失败")
    }
    let event = @channel-gateway.MessageEvent::new(
      "msg-1",
      "milky",
      "acc-1",
      @channel-gateway.Private,
      @channel-gateway.Sender::new("10001"),
      [@channel-gateway.Text("hi")],
    )
    bridge.send_event(event) catch {
      _ => fail("上报失败")
    }
    bridge.close()
  })
  assert_true(methods.contains("event/message.received"))
  assert_true(received[0].contains("msg-1"))
  server.close()
}

///|
test "ipc：动作编码按协议分发" {
  let action = @channel-gateway.BotAction::SendMessage(
    @channel-gateway.SendMessageAction::new(@channel-gateway.Group, "20001", [
      @channel-gateway.Text("hi"),
    ]),
  )
  let action_json = action.to_json()
  let milky = @channel-gateway.encode_action_for("milky", action_json) catch {
    _ => fail("milky 编码失败")
  }
  assert_true(milky.stringify().contains("send_group_message"))
  let onebot = @channel-gateway.encode_action_for("onebot11", action_json) catch {
    _ => fail("onebot 编码失败")
  }
  assert_true(onebot.stringify().contains("send_group_msg"))
  let official = @channel-gateway.encode_action_for("qq-official", action_json) catch {
    _ => fail("qq 官方编码失败")
  }
  assert_true(official.stringify().contains("/v2/groups/20001/messages"))
  let unknown = try {
    let _ = @channel-gateway.encode_action_for("nope", action_json) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(unknown, "rejected")
}
