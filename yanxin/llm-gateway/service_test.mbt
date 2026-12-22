///|
/// 假上游：按 `responses` 顺序逐个应答（每次新建一条连接），请求数记进 `count[0]`。
async fn core_fake_responses(
  server : @socket.TcpServer,
  responses : Array[(Int32, String)],
  count : Array[Int32],
) -> Unit {
  for response in responses {
    let accepted = @async.with_timeout_opt(2000, () => server.accept()) catch {
      _ => None
    }
    match accepted {
      None => break
      Some(pair) => {
        let (conn, _) = pair
        count[0] = count[0] + 1
        let sc = @http.ServerConnection::new(conn)
        let _ = sc.read_request() catch { _ => return }
        let _ = sc.read_all() catch { _ => @utf8.encode("") }
        let (status, body) = response
        let headers : Map[@http.CaseInsensitiveString, String] = Map([])
        headers[@http.CaseInsensitiveString("content-type")] = "application/json"
        sc.send_response(status, "OK", extra_headers=headers) catch { _ => return }
        sc.write(@utf8.encode(body)) catch { _ => () }
        sc.end_response() catch { _ => () }
        sc.close()
      }
    }
  }
  server.close()
}

///|
fn core_gw_config(
  port : Int32,
  governance : String,
  provider_extra : String,
) -> @llm-gateway.GatewayConfig raise {
  @llm-gateway.parse_gateway_config(
    @json.parse(
      "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"http://127.0.0.1:" +
      port.to_string() +
      "/v1\",\"key_ref\":\"k\",\"models\":[\"m1\"]" +
      provider_extra +
      "}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]},\"governance\":" +
      governance +
      "}}",
    ),
  )
}

///|
fn core_chat_body(content : String) -> String {
  "{\"choices\":[{\"message\":{\"content\":\"" +
  content +
  "\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":5}}"
}

///|
fn core_json_text(value : Json, key : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
/// L4：可重试 500 按 `governance.max_attempts` + `retry_base_ms` 重试并成功。
async test "L4：路由对可重试 500 退避重试后成功" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let count : Array[Int32] = [0]
  let responses : Array[(Int32, String)] = [
    (500, "{\"error\":\"boom\"}"),
    (200, core_chat_body("重试成功")),
  ]
  let config = core_gw_config(
    port,
    "{\"max_attempts\":3,\"retry_base_ms\":30}",
    "",
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      core_fake_responses(server, responses, count) catch { _ => () }
    })
    @async.sleep(50)
    let started = @env.now()
    let result = @llm-gateway.chat_with_route(
      config,
      fn(_) { "test-key" },
      "default",
      @llm-gateway.ChatRequest::new("default").with_messages([
        Json::object({
          "role": Json::string("user"),
          "content": Json::string("hi"),
        }),
      ]),
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    let elapsed = @env.now() - started
    assert_eq(result.content, "重试成功")
    assert_eq(count[0], 2)
    // 退避基数 30ms
    assert_true(elapsed >= 25UL)
  })
}

///|
/// L4：400 不可重试，只发一次。
async test "L4：不可重试错误不重试" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let count : Array[Int32] = [0]
  let responses : Array[(Int32, String)] = [(400, "{\"error\":\"bad\"}")]
  let config = core_gw_config(
    port,
    "{\"max_attempts\":3,\"retry_base_ms\":10}",
    "",
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      core_fake_responses(server, responses, count) catch { _ => () }
    })
    @async.sleep(50)
    let code = try {
      let _ = @llm-gateway.chat_with_route(
        config,
        fn(_) { "test-key" },
        "default",
        @llm-gateway.ChatRequest::new("default").with_messages([
          Json::object({
            "role": Json::string("user"),
            "content": Json::string("hi"),
          }),
        ]),
      )
      "NONE"
    } catch {
      error => @llm-gateway.LlmError::error_code(error)
    }
    assert_eq(code, "BAD_REQUEST")
    assert_eq(count[0], 1)
  })
}

///|
/// L4：重试耗尽返回最后一次错误；`chat_with_retry` 与真实路径共用 governance。
async test "L4：重试次数耗尽按 max_attempts 生效" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let count : Array[Int32] = [0]
  let responses : Array[(Int32, String)] = [
    (500, "{}"),
    (500, "{}"),
    (500, "{}"),
    (500, "{}"),
  ]
  let config = core_gw_config(
    port,
    "{\"max_attempts\":3,\"retry_base_ms\":20}",
    "",
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      core_fake_responses(server, responses, count) catch { _ => () }
    })
    @async.sleep(50)
    let started = @env.now()
    let code = try {
      let _ = @llm-gateway.chat_with_retry(
        config,
        fn(_) { "test-key" },
        "default",
        @llm-gateway.ChatRequest::new("default").with_messages([
          Json::object({
            "role": Json::string("user"),
            "content": Json::string("hi"),
          }),
        ]),
      )
      "NONE"
    } catch {
      error => @llm-gateway.LlmError::error_code(error)
    }
    let elapsed = @env.now() - started
    assert_eq(code, "UPSTREAM")
    assert_eq(count[0], 3)
    assert_true(elapsed >= 45UL)
  })
}

///|
/// L10：provider key 缺失显式报 AUTH，不发空 key 请求。
async test "L10：缺失 provider key 显式报 AUTH" {
  let config = core_gw_config(
    1,
    "{\"max_attempts\":2}",
    "",
  )
  let code = try {
    let _ = @llm-gateway.chat_with_route(
      config,
      fn(_) { "" },
      "default",
      @llm-gateway.ChatRequest::new("default"),
    )
    "NONE"
  } catch {
    error => @llm-gateway.LlmError::error_code(error)
  }
  assert_eq(code, "AUTH")
  // provider_keys_from_lookup：缺失即报错；齐全则返回表
  let missing = try {
    let _ = @llm-gateway.provider_keys_from_lookup(config, fn(_) {
      None
    })
    "NONE"
  } catch {
    error => @llm-gateway.LlmError::error_code(error)
  }
  assert_eq(missing, "AUTH")
  let keys = @llm-gateway.provider_keys_from_lookup(config, fn(reference) {
    if reference == "k" {
      Some("secret")
    } else {
      None
    }
  }) catch {
    _ => fail("密钥表校验失败")
  }
  assert_eq(
    @llm-gateway.key_lookup_from_map(keys)("k"),
    "secret",
  )
}

///|
/// L5：RateLimiter 滑动窗口单位行为。
async test "L5：RateLimiter 滑动窗口限额与恢复" {
  let limiter = @llm-gateway.RateLimiter::new(2, window_ms=60)
  assert_eq(limiter.max_requests(), 2)
  assert_eq(limiter.window_ms(), 60)
  assert_true(limiter.try_acquire())
  assert_true(limiter.try_acquire())
  assert_false(limiter.try_acquire())
  assert_eq(limiter.inflight(), 2)
  @async.sleep(90)
  assert_true(limiter.try_acquire())
}

///|
/// L5：每 provider `rate_limit` 在真实路由路径生效（第二次调用被窗口挡住）。
async test "L5：每 provider rate_limit 在路由路径生效" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let count : Array[Int32] = [0]
  let responses : Array[(Int32, String)] = [
    (200, core_chat_body("ok1")),
    (200, core_chat_body("ok2")),
  ]
  let config = core_gw_config(
    port,
    "{\"max_attempts\":1,\"rate_limit_window_ms\":120}",
    ",\"rate_limit\":1",
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      core_fake_responses(server, responses, count) catch { _ => () }
    })
    @async.sleep(50)
    let started = @env.now()
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      Json::object({
        "role": Json::string("user"),
        "content": Json::string("hi"),
      }),
    ])
    let r1 = @llm-gateway.chat_with_route(
      config,
      fn(_) { "test-key" },
      "default",
      request,
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    let r2 = @llm-gateway.chat_with_route(
      config,
      fn(_) { "test-key" },
      "default",
      request,
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    let elapsed = @env.now() - started
    assert_eq(r1.content, "ok1")
    assert_eq(r2.content, "ok2")
    assert_eq(count[0], 2)
    assert_true(elapsed >= 100UL)
  })
}

///|
/// L6：统一 provider adapter trait 覆盖四种协议。
test "L6：ProviderAdapter trait 覆盖四种协议" {
  let protocols : Array[@llm-gateway.Protocol] = [
    @llm-gateway.Protocol::OpenAi,
    @llm-gateway.Protocol::OpenAiResponses,
    @llm-gateway.Protocol::Anthropic,
    @llm-gateway.Protocol::Google,
  ]
  let names : Array[String] = []
  for protocol in protocols {
    names.push(@llm-gateway.adapter_for(protocol).protocol_name())
  }
  assert_eq(names, ["openai", "openai-responses", "anthropic", "google"])
  let google = @llm-gateway.Protocol::Google
  let adapter = @llm-gateway.adapter_for(google)
  assert_eq(
    adapter.models_endpoint("http://x/v1beta"),
    @llm-gateway.models_endpoint(google, "http://x/v1beta"),
  )
  let body = @json.parse(
    "{\"models\":[{\"name\":\"models/gemini-pro\"}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let ids = adapter.parse_models_reply(body)
  assert_eq(ids.length(), 1)
  assert_eq(ids[0], "gemini-pro")
  let (url, _, _) = @llm-gateway.adapter_for(
    @llm-gateway.Protocol::Anthropic,
  ).chat_endpoint(
    "http://x",
    "key",
    @llm-gateway.ChatRequest::new("claude"),
    "claude",
    false,
  )
  assert_eq(url, "http://x/messages")
}

///|
/// L7：`LlmService` 通过 foundation/ipc 提供 llm/chat、llm/embed、llm/models。
async test "L7：LlmService 通过 IPC 提供 llm/chat 与 llm/embed" {
  let sock = "/tmp/yanxin-core-svc-ipc.sock"
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let count : Array[Int32] = [0]
  let responses : Array[(Int32, String)] = [
    (200, core_chat_body("来自IPC")),
    (
      200,
      "{\"object\":\"list\",\"data\":[{\"embedding\":[0.1]}],\"usage\":{\"prompt_tokens\":2,\"total_tokens\":2}}",
    ),
  ]
  let config = core_gw_config(port, "{\"max_attempts\":1}", "")
  let service = @llm-gateway.LlmService::new(
    config,
    fn(_) { "test-key" },
  )
  let ipc_server = @ipc.IpcServer::start(sock) catch {
    _ => fail("启动 IPC 失败")
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      core_fake_responses(server, responses, count) catch { _ => () }
    })
    group.spawn_bg(() => {
      @ipc.IpcServer::serve_forever_async(
        ipc_server,
        async fn(method_name, params) noraise {
          service.handle_ipc(method_name, params)
        },
      ) catch {
        _ => ()
      }
    })
    @async.sleep(80)
    let client = @ipc.IpcClient::connect(sock) catch {
      _ => fail("连接 IPC 失败")
    }
    let chat_params = @json.parse(
      "{\"model\":\"default\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"agent_id\":\"a1\",\"task_id\":\"t1\"}",
    ) catch {
      _ => Json::null()
    }
    let reply = @ipc.IpcClient::request(
      client,
      1,
      "llm/chat",
      chat_params,
    ) catch {
      _ => fail("IPC llm/chat 失败")
    }
    assert_eq(core_json_text(reply, "content"), "来自IPC")
    assert_true(reply.stringify().contains("\"ok\":true"))
    let embed_params = @json.parse(
      "{\"model\":\"default\",\"input\":\"hello\"}",
    ) catch {
      _ => Json::null()
    }
    let embed_reply = @ipc.IpcClient::request(
      client,
      2,
      "llm/embed",
      embed_params,
    ) catch {
      _ => fail("IPC llm/embed 失败")
    }
    assert_true(embed_reply.stringify().contains("0.1"))
    let models_reply = @ipc.IpcClient::request(
      client,
      3,
      "llm/models",
      Json::null(),
    ) catch {
      _ => fail("IPC llm/models 失败")
    }
    assert_true(models_reply.stringify().contains("\"default\""))
    let bad_reply = @ipc.IpcClient::request(
      client,
      4,
      "llm/unknown",
      Json::null(),
    ) catch {
      _ => fail("IPC 未知方法调用失败")
    }
    assert_eq(core_json_text(bad_reply, "error_code"), "UNKNOWN_METHOD")
    @ipc.IpcClient::close(client)
    @async.sleep(100)
    @ipc.IpcServer::close(ipc_server)
  })
}

///|
/// L8：`LlmService` 写 foundation/log 脱敏日志（无 prompt / key）并写真实 usage。
async test "L8：LlmService 脱敏日志 + usage 真实记账" {
  let dir = @fs.tmpdir(prefix="yanxin-core-service-")
  let db = @storage.Db::open(dir + "/svc.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [@llm-gateway.usage_migration()]) catch {
    _ => fail("迁移 usage 表失败")
  }
  let sink = @log.MemorySink::new()
  let logger = @log.Logger::new("llm-test", sink=@log.LogSink::Memory(sink))
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let count : Array[Int32] = [0]
  let responses : Array[(Int32, String)] = [(200, core_chat_body("answer"))]
  let config = core_gw_config(port, "{\"max_attempts\":1}", "")
  let service = @llm-gateway.LlmService::new(
    config,
    fn(_) { "sk-secret-log-key" },
    db=Some(db),
    logger=Some(logger),
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      core_fake_responses(server, responses, count) catch { _ => () }
    })
    @async.sleep(50)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      Json::object({
        "role": Json::string("user"),
        "content": Json::string("SECRET_PROMPT_should_not_log"),
      }),
    ])
    let result = service.chat(
      "default",
      request,
      agent_id="agent-log",
      task_id="task-log",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(result.content, "answer")
    let lines = sink.lines()
    assert_true(lines.length() >= 1)
    let line = lines[lines.length() - 1]
    assert_true(line.contains("\"event\":\"llm.chat\""))
    assert_true(line.contains("\"provider\":\"a\""))
    assert_true(line.contains("\"model\":\"m1\""))
    assert_true(line.contains("\"agent_id\":\"agent-log\""))
    assert_true(line.contains("\"status\":\"ok\""))
    assert_false(line.contains("SECRET_PROMPT_should_not_log"))
    assert_false(line.contains("sk-secret-log-key"))
  })
  let row = db.query_row(
    "SELECT agent_id, task_id, provider, model, input_tokens, output_tokens, status, at_ms FROM llm_usage ORDER BY id DESC LIMIT 1",
  ) catch {
    _ => None
  }
  match row {
    Some(row) => {
      assert_eq(row.get_text(0), "agent-log")
      assert_eq(row.get_text(1), "task-log")
      assert_eq(row.get_text(2), "a")
      assert_eq(row.get_text(3), "m1")
      assert_eq(row.get_int(4), 4L)
      assert_eq(row.get_int(5), 5L)
      assert_eq(row.get_text(6), "ok")
      assert_true(row.get_int(7) > 0L)
    }
    None => fail("LlmService 没有写 usage")
  }
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
/// 假慢流上游：发 200 响应头后停 600ms 才发第一个分片。
async fn core_delayed_sse_upstream(server : @socket.TcpServer) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch { _ => return }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sc.send_response(200, "OK", extra_headers=headers) catch { _ => return }
  sc.flush() catch { _ => () }
  @async.sleep(600)
  sc.write(
    @utf8.encode("data: {\"choices\":[{\"delta\":{\"content\":\"迟\"}}]}\n\n"),
  ) catch {
    _ => ()
  }
  sc.end_response() catch { _ => () }
  sc.close()
  server.close()
}

///|
/// 治理超时：流式调用受 `timeout_ms` 约束（上游迟迟不出分片 → TIMEOUT）。
async test "治理超时：流式调用超过 timeout_ms 返回 TIMEOUT" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let config = core_gw_config(port, "{\"timeout_ms\":80,\"max_attempts\":1}", "")
  @async.with_task_group(group => {
    group.spawn_bg(() => core_delayed_sse_upstream(server))
    @async.sleep(50)
    let started = @env.now()
    let code = try {
      let _ = @llm-gateway.chat_stream_events(
        "http://127.0.0.1:\{port}/v1",
        "test-key",
        @llm-gateway.ChatRequest::new("default").with_messages([
          Json::object({
            "role": Json::string("user"),
            "content": Json::string("hi"),
          }),
        ]),
        "m1",
        fn() { @llm-gateway.StreamCtl::Continue },
        fn(_payload) { @llm-gateway.StreamCtl::Continue },
        timeout_ms=80,
      )
      "NONE"
    } catch {
      error => @llm-gateway.LlmError::error_code(error)
    }
    let elapsed = @env.now() - started
    assert_eq(code, "TIMEOUT")
    // 不应等到上游 600ms 后才返回
    assert_true(elapsed < 500UL)
    let _ = config
  })
}
