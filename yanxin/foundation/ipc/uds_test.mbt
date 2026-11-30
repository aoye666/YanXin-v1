///|
/// UDS 层的最小往返测试：绑定 → 连接 → 双向读写。
///
/// 用 `@async.with_task_group` 并行起 server 与 client，
/// 与现有 `openai_test.mbt` 的假 server 模式一致。
async test "UDS 服务器与客户端完成一次往返" {
  @async.with_task_group(group => {
    let path = "/tmp/yanxin-uds-roundtrip.sock"
    group.spawn_bg(() => {
      let server = @ipc.UdsServer::bind(path) catch { _ => return }
      let conn = server.accept() catch {
        _ => {
          server.close()
          return
        }
      }
      let input = conn.read_until("\n") catch { _ => None }
      match input {
        Some(text) => conn.write(@utf8.encode("echo:" + text)) catch { _ => () }
        None => ()
      }
      conn.close()
      server.close()
    })
    // 给 server 一点时间完成 bind
    @async.sleep(100)
    let client = @ipc.UdsConn::connect(path) catch {
      _ => fail("UDS 客户端连接失败")
    }
    client.write(@utf8.encode("hello\n")) catch {
      _ => fail("UDS 写入失败")
    }
    let response = client.read_until("\n") catch { _ => None }
    client.close()
    assert_eq(response, Some("echo:hello"))
  })
}

///|
async test "sockaddr_un 编码：family 与路径布局正确" {
  let addr = @ipc.unix_addr("/tmp/a.sock")
  assert_eq(addr.length(), @ipc.SOCKADDR_UN_SIZE)
  assert_eq(addr[0], b'\x01')
  assert_eq(addr[1], b'\x00')
  assert_eq(addr[2], b'/')
  assert_eq(addr[3], b't')
  assert_eq(addr[4], b'm')
  assert_eq(addr[5], b'p')
  assert_eq(addr[12], b'k')
  assert_eq(addr[13], b'\x00')
}

///|
async test "超长路径被拒绝" {
  let buf = StringBuilder()
  buf.write_string("/tmp/")
  for _ in 0..<120 {
    buf.write_char('x')
  }
  let too_long = buf.to_string()
  let outcome = try {
    let _ = @ipc.unix_addr(too_long)
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}
