///|
/// 测试辅助：根据假上游 base_url 造一份单 provider / 单别名的网关配置。
fn core_gateway_config(upstream_base : String) -> @llm-gateway.GatewayConfig raise {
  @llm-gateway.parse_gateway_config(
    @json.parse(
      "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"" +
      upstream_base +
      "\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
    ),
  ) catch {
    _ => fail("解析网关配置失败")
  }
}

///|
/// 测试辅助：网关只接一个请求，交给 `handle_request` 处理。
async fn core_serve_once(
  server : @socket.TcpServer,
  config : @llm-gateway.GatewayConfig,
  db : @storage.Db?,
  limiter : @llm-gateway.Limiter?,
) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let request = sc.read_request() catch { _ => return }
  match limiter {
    Some(limiter) =>
      @llm-gateway.handle_request(
        config, fn(_) { "test-key" }, db, request, sc, limiter~,
      )
    None =>
      @llm-gateway.handle_request(
        config, fn(_) { "test-key" }, db, request, sc,
      )
  }
  sc.close()
  server.close()
}

///|
/// 假流式上游：发第一片后等 `gap_ms`，再发第二片与带 usage 的末片。
async fn core_slow_sse_upstream(
  server : @socket.TcpServer,
  accepted : Array[Bool],
  gap_ms : Int32,
) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  accepted.push(true)
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch { _ => return }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sc.send_response(200, "OK", extra_headers=headers) catch { _ => return }
  sc.write(
    @utf8.encode("data: {\"choices\":[{\"delta\":{\"content\":\"你\"}}]}\n\n"),
  ) catch { _ => return }
  sc.flush() catch { _ => () }
  @async.sleep(gap_ms)
  let rest =
    #|data: {"choices":[{"delta":{"content":"好"}}]}
    #|data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":2}}
    #|data: [DONE]
    #|
  sc.write(@utf8.encode(rest)) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
  server.close()
}

///|
/// 假 embeddings 上游：返回 OpenAI 兼容形状（带 usage）。
async fn core_embeddings_upstream(
  server : @socket.TcpServer,
  accepted : Array[Bool],
) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  accepted.push(true)
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch { _ => return }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(200, "OK", extra_headers=headers) catch { _ => return }
  sc.write(
    @utf8.encode(
      "{\"object\":\"list\",\"data\":[{\"object\":\"embedding\",\"index\":0,\"embedding\":[0.1]}],\"model\":\"m1\",\"usage\":{\"prompt_tokens\":3,\"total_tokens\":3}}",
    ),
  ) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
  server.close()
}

///|
/// 假失败上游：返回 500。
async fn core_failing_upstream(
  server : @socket.TcpServer,
  accepted : Array[Bool],
) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  accepted.push(true)
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch { _ => return }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(500, "Internal Server Error", extra_headers=headers) catch {
    _ => return
  }
  sc.write(@utf8.encode("{\"error\":\"boom\"}")) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
  server.close()
}

///|
/// L1：网关流式必须边读上游边写 SSE，不能把上游全部分片缓冲完再一次性写。
async test "L1：网关流式边读上游边写 SSE（不缓冲整包）" {
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  let accepted : Array[Bool] = []
  let gateway = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let gateway_port = gateway.addr.port()
  let config = core_gateway_config("http://127.0.0.1:\{upstream_port}/v1")
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      core_slow_sse_upstream(upstream, accepted, 500)
    })
    group.spawn_bg(no_wait=true, () => {
      core_serve_once(gateway, config, None, None)
    })
    @async.sleep(60)
    let client = @http.post_stream(
      "http://127.0.0.1:\{gateway_port}/v1/chat/completions",
    ) catch {
      _ => fail("连接网关失败")
    }
    client.write(
      @utf8.encode(
        "{\"model\":\"default\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"stream\":true}",
      ),
    )
    client.flush()
    let response = client.end_request()
    assert_eq(response.code, 200)
    let started = @env.now()
    let received = StringBuilder()
    let mut seen_first = false
    while !seen_first {
      let next = client.read_some(max_len=4096) catch { _ => None }
      match next {
        Some(bytes) => {
          received.write_string(@utf8.decode(bytes) catch { _ => "" })
          if received.to_string().contains("你") {
            seen_first = true
          }
        }
        None => break
      }
    }
    assert_true(seen_first)
    let elapsed = @env.now() - started
    // 上游还要睡 500ms；第一段必须在这之前到达，证明是增量写而不是整包回放。
    assert_true(elapsed < 400)
    let rest = client.read_all().text() catch { _ => "" }
    received.write_string(rest)
    let all = received.to_string()
    assert_true(all.contains("好"))
    assert_true(all.contains("data: [DONE]"))
    assert_true(all.contains("\"chat.completion.chunk\""))
    client.close()
  })
}

///|
/// L2：流式请求也要走并发限流——限流位占满时，上游不应收到请求。
async test "L2：流式请求经过并发限流" {
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  let accepted : Array[Bool] = []
  let gateway = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let gateway_port = gateway.addr.port()
  let config = core_gateway_config("http://127.0.0.1:\{upstream_port}/v1")
  let limiter = @llm-gateway.Limiter::new(1)
  assert_true(limiter.try_acquire())
  let done : Array[Bool] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      core_slow_sse_upstream(upstream, accepted, 10)
    })
    group.spawn_bg(no_wait=true, () => {
      core_serve_once(gateway, config, None, Some(limiter))
    })
    group.spawn_bg(no_wait=true, () => {
      let (_, data) = @http.post(
        "http://127.0.0.1:\{gateway_port}/v1/chat/completions",
        "{\"model\":\"default\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"stream\":true}",
      ) catch {
        _ => return
      }
      let _ = data.text() catch { _ => "" }
      done.push(true)
    })
    @async.sleep(120)
    // 限流位被外部占着：流式请求必须卡在 acquire，还没连上游。
    assert_eq(accepted.length(), 0)
    assert_eq(done.length(), 0)
    limiter.release()
    @async.sleep(300)
    assert_eq(accepted.length(), 1)
    assert_eq(done.length(), 1)
  })
  assert_eq(limiter.current(), 0)
}

///|
/// L2：embeddings 请求也要走并发限流。
async test "L2：embeddings 请求经过并发限流" {
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  let accepted : Array[Bool] = []
  let gateway = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let gateway_port = gateway.addr.port()
  let config = core_gateway_config("http://127.0.0.1:\{upstream_port}/v1")
  let limiter = @llm-gateway.Limiter::new(1)
  assert_true(limiter.try_acquire())
  let codes : Array[Int] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      core_embeddings_upstream(upstream, accepted)
    })
    group.spawn_bg(no_wait=true, () => {
      core_serve_once(gateway, config, None, Some(limiter))
    })
    group.spawn_bg(no_wait=true, () => {
      let (response, data) = @http.post(
        "http://127.0.0.1:\{gateway_port}/v1/embeddings",
        "{\"model\":\"default\",\"input\":\"hi\"}",
      ) catch {
        _ => return
      }
      codes.push(response.code)
      let _ = data.text() catch { _ => "" }
    })
    @async.sleep(120)
    assert_eq(accepted.length(), 0)
    assert_eq(codes.length(), 0)
    limiter.release()
    @async.sleep(300)
    assert_eq(accepted.length(), 1)
    assert_eq(codes.length(), 1)
    assert_eq(codes[0], 200)
  })
  assert_eq(limiter.current(), 0)
}

///|
/// L3：流式请求结束后写真实 usage（at_ms / agent / task / provider / model /
/// duration / status 都由真实调用产生，token 取上游末片回报）。
async test "L3：流式请求写入真实 usage 字段" {
  let dir = @fs.tmpdir(prefix="yanxin-core-usage-stream-")
  let db = @storage.Db::open(dir + "/usage.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [@llm-gateway.usage_migration()]) catch {
    _ => fail("迁移 usage 表失败")
  }
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  let accepted : Array[Bool] = []
  let gateway = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let gateway_port = gateway.addr.port()
  let config = core_gateway_config("http://127.0.0.1:\{upstream_port}/v1")
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      core_slow_sse_upstream(upstream, accepted, 10)
    })
    group.spawn_bg(no_wait=true, () => {
      core_serve_once(gateway, config, Some(db), None)
    })
    @async.sleep(60)
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("x-yanxin-agent")] = "agent-1"
    headers[@http.CaseInsensitiveString("x-yanxin-task")] = "task-1"
    let (response, data) = @http.post(
      "http://127.0.0.1:\{gateway_port}/v1/chat/completions",
      "{\"model\":\"default\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"stream\":true}",
      headers~,
    )
    assert_eq(response.code, 200)
    let text = data.text() catch { _ => "" }
    assert_true(text.contains("data: [DONE]"))
  })
  let row = db.query_row(
    "SELECT at_ms, agent_id, task_id, provider, model, input_tokens, output_tokens, duration_ms, status, error_code FROM llm_usage ORDER BY id DESC LIMIT 1",
  ) catch {
    _ => None
  }
  match row {
    Some(row) => {
      assert_true(row.get_int(0) > 0L)
      assert_eq(row.get_text(1), "agent-1")
      assert_eq(row.get_text(2), "task-1")
      assert_eq(row.get_text(3), "a")
      assert_eq(row.get_text(4), "m1")
      assert_eq(row.get_int(5), 5L)
      assert_eq(row.get_int(6), 2L)
      assert_true(row.get_int(7) >= 0L)
      assert_eq(row.get_text(8), "ok")
      assert_eq(row.get_text(9), "")
    }
    None => fail("流式路径没有写 usage")
  }
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
/// L3：embeddings 路径写 usage，token 取响应里的 usage。
async test "L3：embeddings 请求写入 usage" {
  let dir = @fs.tmpdir(prefix="yanxin-core-usage-embed-")
  let db = @storage.Db::open(dir + "/usage.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [@llm-gateway.usage_migration()]) catch {
    _ => fail("迁移 usage 表失败")
  }
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  let accepted : Array[Bool] = []
  let gateway = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let gateway_port = gateway.addr.port()
  let config = core_gateway_config("http://127.0.0.1:\{upstream_port}/v1")
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      core_embeddings_upstream(upstream, accepted)
    })
    group.spawn_bg(no_wait=true, () => {
      core_serve_once(gateway, config, Some(db), None)
    })
    @async.sleep(60)
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("x-yanxin-agent")] = "agent-e"
    let (response, data) = @http.post(
      "http://127.0.0.1:\{gateway_port}/v1/embeddings",
      "{\"model\":\"default\",\"input\":\"hi\"}",
      headers~,
    )
    assert_eq(response.code, 200)
    let _ = data.text() catch { _ => "" }
  })
  let row = db.query_row(
    "SELECT at_ms, agent_id, provider, model, input_tokens, output_tokens, status, error_code FROM llm_usage ORDER BY id DESC LIMIT 1",
  ) catch {
    _ => None
  }
  match row {
    Some(row) => {
      assert_true(row.get_int(0) > 0L)
      assert_eq(row.get_text(1), "agent-e")
      assert_eq(row.get_text(2), "a")
      assert_eq(row.get_text(3), "m1")
      assert_eq(row.get_int(4), 3L)
      assert_eq(row.get_int(5), 0L)
      assert_eq(row.get_text(6), "ok")
      assert_eq(row.get_text(7), "")
    }
    None => fail("embeddings 路径没有写 usage")
  }
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
/// L3：错误路径也写 usage（provider / model / 状态真实，at_ms 非 0）。
async test "L3：上游失败路径写入 error usage" {
  let dir = @fs.tmpdir(prefix="yanxin-core-usage-err-")
  let db = @storage.Db::open(dir + "/usage.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [@llm-gateway.usage_migration()]) catch {
    _ => fail("迁移 usage 表失败")
  }
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  let accepted : Array[Bool] = []
  let gateway = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let gateway_port = gateway.addr.port()
  let config = core_gateway_config("http://127.0.0.1:\{upstream_port}/v1")
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      core_failing_upstream(upstream, accepted)
    })
    group.spawn_bg(no_wait=true, () => {
      core_serve_once(gateway, config, Some(db), None)
    })
    @async.sleep(60)
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("x-yanxin-agent")] = "agent-err"
    headers[@http.CaseInsensitiveString("x-yanxin-task")] = "task-err"
    let (response, data) = @http.post(
      "http://127.0.0.1:\{gateway_port}/v1/chat/completions",
      "{\"model\":\"default\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}",
      headers~,
    )
    assert_eq(response.code, 502)
    let _ = data.text() catch { _ => "" }
  })
  let row = db.query_row(
    "SELECT at_ms, agent_id, task_id, provider, model, duration_ms, status, error_code FROM llm_usage ORDER BY id DESC LIMIT 1",
  ) catch {
    _ => None
  }
  match row {
    Some(row) => {
      assert_true(row.get_int(0) > 0L)
      assert_eq(row.get_text(1), "agent-err")
      assert_eq(row.get_text(2), "task-err")
      assert_eq(row.get_text(3), "a")
      assert_eq(row.get_text(4), "m1")
      assert_true(row.get_int(5) >= 0L)
      assert_eq(row.get_text(6), "error")
      assert_eq(row.get_text(7), "UPSTREAM")
    }
    None => fail("错误路径没有写 usage")
  }
  db.close()
  @fs.rmdir(dir, recursive=true)
}
