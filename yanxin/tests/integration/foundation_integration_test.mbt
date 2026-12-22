///|
/// 集成测试：IPC 服务重启后客户端自动重连（真实 UDS + 两个服务端实例）。
async test "integration：IPC 断线后自动重连" {
  let dir = @fs.tmpdir(prefix="yanxin-core-integ-")
  let path = dir + "/ipc.sock"
  let server1 = @ipc.IpcServer::start(path) catch {
    _ => fail("启动第一个 IPC 服务失败")
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_forever(server1, fn(_m, p) { p }) catch {
        _ => ()
      }
    })
    @async.sleep(60)
    let client = @ipc.IpcClient::connect(path) catch {
      _ => fail("连接 IPC 失败")
    }
    let r1 = @ipc.IpcClient::request(client, 1, "echo", Json::string("one")) catch {
      _ => fail("首次请求失败")
    }
    assert_eq(r1, Json::string("one"))
    // 客户端先断开，等读循环看到 EOF，再关旧服务端
    @ipc.IpcClient::disconnect(client)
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
    // 不显式 reconnect：request 在连接失败时自动重连并重试一次
    let r2 = @ipc.IpcClient::request(client, 2, "echo", Json::string("two")) catch {
      _ => fail("自动重连后请求失败")
    }
    assert_eq(r2, Json::string("two"))
    assert_true(@ipc.IpcClient::reconnect_count(client) >= 1)
    @ipc.IpcClient::close(client)
    @async.sleep(50)
    @ipc.IpcServer::close(server2)
  })
  @fs.rmdir(dir, recursive=true)
}

///|
/// 集成测试：IPC 请求队列背压——超过队列上限直接回 `IPC queue full` 并写审计。
async test "integration：IPC 队列背压写审计" {
  let dir = @fs.tmpdir(prefix="yanxin-core-integ-")
  let path = dir + "/ipc.sock"
  let audit_path = dir + "/audit.jsonl"
  let server = @ipc.IpcServer::start(
    path,
    queue_limit=2,
    audit_path=audit_path,
  ) catch {
    _ => fail("启动 IPC 服务失败")
  }
  let started : Array[Bool] = [false]
  let released : Array[Bool] = [false]
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_once_async(server, async fn(_m, params) noraise {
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
    // 先发 id=1，等它真正进入在途 handler（gate 未放开前不结束）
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
    // 再灌 id=2..4：队列容量 2 时 2/3 排队，4 超限报错
    for id in 2..=4 {
      client.write(
        @utf8.encode(
          @ipc.encode_request(id, "echo", Json::number(id.to_double())) + "\n",
        ),
      ) catch {
        _ => ()
      }
    }
    // 在途请求被 gate 卡住，第一条响应必然是 id=4 的背压错误
    let error_line = client.read_until("\n") catch { _ => None }
    match error_line {
      Some(text) =>
        match @ipc.decode(text.trim()) {
          Some(@ipc.Message::Response(id~, error~, ..)) => {
            assert_eq(id, 4)
            assert_true(error.contains("queue full"))
          }
          _ => fail("非预期响应")
        }
      None => fail("读取背压响应时连接已关闭")
    }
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
    // 审计是异步落盘的，等它写完再断言
    @async.sleep(80)
    let audit_text = @fs.read_file(audit_path).text() catch { _ => "" }
    assert_true(audit_text.contains("ipc.queue_full"))
    client.close()
    @async.sleep(50)
    @ipc.IpcServer::close(server)
  })
  @fs.rmdir(dir, recursive=true)
}

///|
/// 集成测试：日志文件真实落盘，超过 14 天的旧日志被清理，当天日志写入正常。
async test "integration：日志落盘与 14 天保留" {
  let dir = @fs.tmpdir(prefix="yanxin-core-integ-")
  let today = @env.now() / 86_400_000UL
  let old = dir + "/app." + (today - 15UL).to_string() + ".log"
  @fs.write_file(
    old,
    @utf8.encode("old log"),
    create_mode=@fs.CreateMode::CreateOrTruncate,
  ) catch {
    _ => fail("写旧日志失败")
  }
  let sink = @log.FileSink::new(dir, "app")
  let logger = @log.Logger::new("integration", sink=@log.LogSink::File(sink))
  logger.info("integration", "hello foundation")
  assert_false(@fs.exists(old))
  let current = sink.current_path()
  assert_true(current != "")
  let content = @fs.read_file(current).text() catch { _ => "" }
  assert_true(content.contains("hello foundation"))
  @fs.rmdir(dir, recursive=true)
}
