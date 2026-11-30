///|
test "JSON-RPC 编解码" {
  let request = @ipc.encode_request(7, "echo", Json::string("hi"))
  let parsed = @ipc.decode(request)
  match parsed {
    Some(@ipc.Message::Request(id~, method_name~, params~)) => {
      assert_eq(id, 7)
      assert_eq(method_name, "echo")
      assert_eq(params, Json::string("hi"))
    }
    _ => fail("request decode failed")
  }
  let response = @ipc.encode_response(7, Json::string("ok"))
  match @ipc.decode(response) {
    Some(@ipc.Message::Response(id~, result~, error~)) => {
      assert_eq(id, 7)
      assert_eq(result, Json::string("ok"))
      assert_eq(error, "")
    }
    _ => fail("response decode failed")
  }
  let event = @ipc.encode_event("tick", Json::number(1.0))
  match @ipc.decode(event) {
    Some(@ipc.Message::Event(event~, data~)) => {
      assert_eq(event, "tick")
      assert_eq(data, Json::number(1.0))
    }
    _ => fail("event decode failed")
  }
}

///|
test "消息大小上限" {
  assert_true(@ipc.within_limit("{}"))
  let big = "x".repeat(8_388_609)
  assert_false(@ipc.within_limit(big))
}

///|
async test "IPC 请求/响应" {
  let path = "/tmp/yanxin-ipc-request.sock"
  let server = @ipc.IpcServer::start(path)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_once(server, fn(method_name, params) {
        if method_name == "echo" {
          params
        } else {
          Json::null()
        }
      }) catch {
        _ => ()
      }
    })
    @async.sleep(50)
    let client = @ipc.IpcClient::connect(server.socket_path())
    let result = @ipc.IpcClient::request(
      client,
      1,
      "echo",
      Json::string("hello"),
    )
    assert_eq(result, Json::string("hello"))
    @ipc.IpcClient::close(client)
  })
  @ipc.IpcServer::close(server)
}

///|
async test "IPC 请求超时" {
  let path = "/tmp/yanxin-ipc-timeout.sock"
  let server = @ipc.IpcServer::start(path)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let conn = server.server.accept() catch { _ => return }
      defer conn.close()
      let _ = conn.read_until("\n") catch { _ => return }
      @async.sleep(1000)
    })
    @async.sleep(50)
    let client = @ipc.IpcClient::connect(server.socket_path())
    let timed_out = try {
      let _ = @ipc.IpcClient::request(
        client,
        1,
        "slow",
        Json::null(),
        timeout_ms=100,
      )
      false
    } catch {
      _ => true
    }
    assert_true(timed_out)
    @ipc.IpcClient::close(client)
  })
  @ipc.IpcServer::close(server)
}
