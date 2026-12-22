///|
async test "gateway：连接失败按退避重试并降级" {
  let account = @channel-gateway.ChannelAccount::new(
    "acc-1",
    "milky",
    "agent-1",
    endpoint="ws://127.0.0.1:1",
  )
  let router = @channel-gateway.Router::new("agent-1")
  let events : Array[String] = []
  let audit_path = "/tmp/yanxin-console-gateway-audit-\{@env.now()}.jsonl"
  let audit = @audit.AuditLog::new(audit_path)
  let gateway = @channel-gateway.Gateway::new(
    [account],
    router,
    async fn(event) { events.push(event.id) },
    audit=audit,
    backoff_base_ms=20,
    max_backoff_ms=50,
    max_attempts=1,
  )
  @async.with_task_group(group => {
    gateway.run(group)
    @async.sleep(1500)
  })
  assert_eq(gateway.status_of("acc-1"), "degraded")
  assert_eq(gateway.attempts_of("acc-1"), 1)
  assert_true(gateway.last_error_of("acc-1") != "")
  @fs.remove(audit_path) catch {
    _ => ()
  }
}

///|
async test "gateway：解析失败的消息写审计，不再静默丢弃" {
  let audit_path = "/tmp/yanxin-console-gateway-parse-\{@env.now()}.jsonl"
  let _ = @fs.remove(audit_path) catch { _ => () }
  let audit = @audit.AuditLog::new(audit_path)
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let account = @channel-gateway.ChannelAccount::new(
    "acc-bad",
    "milky",
    "agent-1",
    endpoint="ws://127.0.0.1:\{port}",
  )
  let router = @channel-gateway.Router::new("agent-1")
  let gateway = @channel-gateway.Gateway::new(
    [account],
    router,
    async fn(_event) {  },
    audit=audit,
    backoff_base_ms=20,
    max_backoff_ms=50,
    max_attempts=1,
  )
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      let (conn, _addr) = server.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let request = sc.read_request() catch {
        _ => {
          sc.close()
          return
        }
      }
      let ws = @websocket.from_http_server(request, sc) catch { _ => return }
      defer ws.close()
      ws.send_text("not-a-valid-message-payload") catch { _ => () }
      @async.sleep(300)
    })
    gateway.run(group)
    @async.sleep(400)
  })
  let text = @audit.AuditLog::read_all(audit) catch { _ => "" }
  assert_true(text.contains("channel.parse_failed"))
  assert_true(text.contains("not-a-valid-message-payload"))
  assert_true(text.contains("acc-bad"))
  assert_eq(@audit.AuditLog::verify(audit) catch { _ => Some(-1) }, None)
  @fs.remove(audit_path) catch { _ => () }
}
