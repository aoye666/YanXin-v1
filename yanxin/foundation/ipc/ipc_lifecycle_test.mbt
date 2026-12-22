///|
/// F1：服务端重启后，客户端能自动重连（也验证显式 reconnect）。
async test "IPC：断线后自动重连" {
  let path = "/tmp/yanxin-core-ipc-reconnect.sock"
  let server1 = @ipc.IpcServer::start(path) catch {
    _ => fail("启动 IPC 服务失败")
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_forever(server1, fn(_m, p) { p }) catch {
        _ => ()
      }
    })
    @async.sleep(60)
    let client = @ipc.IpcClient::connect(server1.socket_path()) catch {
      _ => fail("连接 IPC 失败")
    }
    let r1 = @ipc.IpcClient::request(client, 1, "echo", Json::string("one")) catch {
      _ => fail("首次请求失败")
    }
    assert_eq(r1, Json::string("one"))
    // 客户端先断开（服务端读循环看到 EOF，serve_once 退出），再关旧服务端
    assert_true(@ipc.IpcClient::is_connected(client))
    @ipc.IpcClient::disconnect(client)
    assert_false(@ipc.IpcClient::is_connected(client))
    @async.sleep(80)
    @ipc.IpcServer::close(server1)
    @async.sleep(80)
    let server2 = @ipc.IpcServer::start(path) catch {
      _ => fail("重启 IPC 服务失败")
    }
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_forever(server2, fn(_m, p) { p }) catch {
        _ => ()
      }
    })
    @async.sleep(80)
    // 不显式 reconnect：request 在写/读失败时自动重连并重试一次
    let r2 = @ipc.IpcClient::request(client, 2, "echo", Json::string("two")) catch {
      _ => fail("自动重连后请求失败")
    }
    assert_eq(r2, Json::string("two"))
    assert_true(@ipc.IpcClient::reconnect_count(client) >= 1)
    // 显式 reconnect 也可用
    @ipc.IpcClient::reconnect(client) catch { _ => fail("显式重连失败") }
    let r3 = @ipc.IpcClient::request(client, 3, "echo", Json::string("three")) catch {
      _ => fail("显式重连后请求失败")
    }
    assert_eq(r3, Json::string("three"))
    @ipc.IpcClient::close(client)
    @async.sleep(50)
    @ipc.IpcServer::close(server2)
  })
}

///|
/// F2：取消在途请求（协议层 cancel 方法 + 请求 id 关联）。
async test "IPC：取消在途请求后连接仍可用" {
  let path = "/tmp/yanxin-core-ipc-cancel.sock"
  let server = @ipc.IpcServer::start(path) catch {
    _ => fail("启动 IPC 服务失败")
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_once_async(server, async fn(method_name, _params) noraise {
        if method_name == "slow" {
          @async.sleep(600)
        }
        Json::string(method_name)
      }) catch {
        _ => ()
      }
    })
    @async.sleep(60)
    let client = @ipc.IpcClient::connect(path) catch {
      _ => fail("连接 IPC 失败")
    }
    let results : Array[String] = []
    group.spawn_bg(() => {
      let outcome = try {
        let value = @ipc.IpcClient::request(client, 7, "slow", Json::null())
        "ok:" + value.stringify()
      } catch {
        @ipc.IpcError::IpcError(message~) => message
        _ => "unknown error"
      }
      results.push(outcome)
    })
    @async.sleep(150)
    @ipc.IpcClient::cancel(client, 7) catch { _ => () }
    @async.sleep(200)
    assert_eq(results.length(), 1)
    assert_true(results[0].contains("request cancelled"))
    // 取消后同一条连接还能正常请求
    let after = @ipc.IpcClient::request(client, 8, "fast", Json::string("ok")) catch {
      _ => fail("取消后请求失败")
    }
    assert_eq(after, Json::string("fast"))
    @ipc.IpcClient::close(client)
    @async.sleep(50)
    @ipc.IpcServer::close(server)
  })
}

///|
/// F3：队列 1000 上限/可配置上限 + 超限直接报错 + 背压写审计。
async test "IPC：队列上限与背压报错（含审计）" {
  let path = "/tmp/yanxin-core-ipc-queue.sock"
  let audit_path = "/tmp/yanxin-core-ipc-audit.jsonl"
  // 清掉上次残留（-f 风格：文件不存在也无妨）
  @fs.remove(audit_path) catch { _ => () }
  let server = @ipc.IpcServer::start(
    path,
    queue_limit=2,
    audit_path=audit_path,
  ) catch {
    _ => fail("启动 IPC 服务失败")
  }
  assert_eq(server.queue_limit(), 2)
  let started : Array[Bool] = [false]
  let released : Array[Bool] = [false]
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_once_async(server, async fn(_method, params) noraise {
        started[0] = true
        while !released[0] {
          @async.sleep(10)
        }
        params
      }) catch {
        _ => ()
      }
    })
    @async.sleep(60)
    let client = @ipc.UdsConn::connect(path) catch {
      _ => fail("连接 IPC 失败")
    }
    // 先发 id=1，等 handler 真正进入在途状态（gate 未放开前它不会结束）
    client.write(
      @utf8.encode(@ipc.encode_request(1, "echo", Json::number(1.0)) + "\n"),
    ) catch {
      _ => fail("写请求失败")
    }
    let mut wait_rounds = 0
    while !started[0] && wait_rounds < 100 {
      @async.sleep(10)
      wait_rounds = wait_rounds + 1
    }
    assert_true(started[0])
    // 再灌入 id=2..6：队列容量 2，2/3 排队，4/5/6 超限直接报错
    for id in 2..=6 {
      client.write(
        @utf8.encode(
          @ipc.encode_request(id, "echo", Json::number(id.to_double())) + "\n",
        ),
      ) catch {
        _ => ()
      }
    }
    // 在途请求被 gate 卡住，前 3 条响应必然是 4/5/6 的背压错误
    let full_ids : Array[Int32] = []
    for _ in 0..<3 {
      let line = client.read_until("\n") catch { _ => None }
      match line {
        Some(text) =>
          match @ipc.decode(text.trim()) {
            Some(@ipc.Message::Response(id~, error~, ..)) => {
              if error.contains("queue full") {
                full_ids.push(id)
              } else {
                fail("预期背压错误，实际：" + error)
              }
            }
            _ => fail("非预期响应")
          }
        None => fail("读取背压响应时连接已关闭")
      }
    }
    assert_eq(full_ids.length(), 3)
    assert_true(full_ids.contains(4))
    assert_true(full_ids.contains(5))
    assert_true(full_ids.contains(6))
    released[0] = true
    let ok_ids : Array[Int32] = []
    for _ in 0..<3 {
      let line = client.read_until("\n") catch { _ => None }
      match line {
        Some(text) =>
          match @ipc.decode(text.trim()) {
            Some(@ipc.Message::Response(id~, error~, ..)) => {
              if error == "" {
                ok_ids.push(id)
              } else {
                fail("非预期错误响应：" + error)
              }
            }
            _ => fail("非预期响应")
          }
        None => fail("读取成功响应时连接已关闭")
      }
    }
    assert_eq(ok_ids.length(), 3)
    assert_true(ok_ids.contains(1))
    assert_true(ok_ids.contains(2))
    assert_true(ok_ids.contains(3))
    client.close()
    let audit_text = @fs.read_file(audit_path).text() catch { _ => "" }
    assert_true(audit_text.contains("ipc.queue_full"))
    @async.sleep(50)
    @ipc.IpcServer::close(server)
  })
  @fs.remove(audit_path) catch { _ => () }
}
