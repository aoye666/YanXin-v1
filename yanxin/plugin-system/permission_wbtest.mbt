///|
/// 白盒测试：核心 → 插件的 RPC 在发出前就过能力门。
///
/// 这里手工拼一条未连上读写循环的 `PluginConnection`，如果权限判定漏了，
/// `tool/call` / `event/dispatch` 就会真的去写 socket 并卡在等响应上；
/// 现在必须在 `proc.call` 里直接抛 `PermissionDenied`。
async test "RPC 能力门：缺 tool / event 能力时不发送请求" {
  @async.with_task_group(group => {
    let dir = "/tmp/yanxin-tools-gate-\{@env.now()}"
    @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
      _ => fail("建临时目录失败")
    }
    let socket = dir + "/p.sock"
    let server = @ipc.UdsServer::bind(socket) catch { _ => fail("bind 失败") }
    let conn = @ipc.UdsConn::connect(socket) catch { _ => fail("connect 失败") }
    let manifest = parse_manifest(
      "{\"id\":\"a.gate\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/x\"}}",
      dir,
    ) catch {
      _ => fail("构造 manifest 失败")
    }
    let child = @proc.spawn(group, "/bin/true", []) catch {
      _ => fail("spawn 失败")
    }
    let connection : PluginConnection = {
      conn,
      manifest,
      services: None,
      group,
      pending: Map([]),
      host_queue: @aqueue.Queue(kind=@aqueue.Unbounded),
      write_lock: @async.Mutex::Mutex(),
      read_task: None,
      host_task: None,
      next_id: 1,
      closed: false,
    }
    let proc : PluginProcess = {
      manifest,
      child,
      conn: connection,
      socket_path: socket,
      tools: [],
    }
    let tool_outcome = try {
      let _ = call_tool(proc, "echo", Json::null())
      "accepted"
    } catch {
      PluginProcessError::PermissionDenied(message~) =>
        if message.contains("permission_denied") {
          "denied"
        } else {
          "wrong_message"
        }
      _ => "wrong_error"
    }
    assert_eq(tool_outcome, "denied")
    let event_outcome = try {
      let _ = dispatch_event(proc, "world.tick", Json::null())
      "accepted"
    } catch {
      PluginProcessError::PermissionDenied(message~) =>
        if message.contains("permission_denied") {
          "denied"
        } else {
          "wrong_message"
        }
      _ => "wrong_error"
    }
    assert_eq(event_outcome, "denied")
    connection.close()
    server.close()
    @fs.rmdir(dir, recursive=true) catch {
      _ => ()
    }
  })
}
