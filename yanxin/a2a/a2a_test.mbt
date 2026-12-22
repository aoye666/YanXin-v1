///|
test "a2a：AgentCard 往返与解析" {
  let card = @a2a.AgentCard::new(
    "peer",
    "远端 Agent",
    "https://peer.example.com",
    skills=[("chat", "对话")],
  )
  let json = card.to_json()
  let parsed = @a2a.parse_agent_card(json) catch {
    error => fail(@a2a.A2aError::message(error))
  }
  assert_eq(parsed.name, "peer")
  assert_eq(parsed.url, "https://peer.example.com")
  assert_eq(parsed.skills.length(), 1)
  assert_false(parsed.streaming)
  // 缺 name 必须拒绝
  let bad = try {
    let _ = @a2a.parse_agent_card(@json.parse("{\"url\":\"x\"}")) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(bad, "rejected")
}

///|
test "a2a：文本抽取兼容 Message.parts 与 Task.artifacts" {
  let message = @json.parse(
    "{\"kind\":\"message\",\"role\":\"agent\",\"parts\":[{\"kind\":\"text\",\"text\":\"你好\"},{\"kind\":\"text\",\"text\":\"呀\"}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  assert_eq(@a2a.extract_text(message), "你好呀")
  let task = @json.parse(
    "{\"kind\":\"task\",\"artifacts\":[{\"parts\":[{\"text\":\"任务结果\"}]}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  assert_eq(@a2a.extract_text(task), "任务结果")
}

///|
test "a2a：请求文本抽取与卡片 URL" {
  let message = @a2a.build_user_message("你好")
  let params = Json::object({ "message": message })
  assert_eq(@a2a.extract_request_text(params), "你好")
  assert_eq(
    @a2a.agent_card_url("https://peer.example.com"),
    "https://peer.example.com/.well-known/agent-card.json",
  )
  assert_eq(
    @a2a.agent_card_url("https://peer.example.com/"),
    "https://peer.example.com/.well-known/agent-card.json",
  )
}

///|
test "a2a：配置解析（enabled 缺省 true，跳过无名项，token 可配置）" {
  let root = @json.parse(
    "{\"a2a\":{\"agents\":[{\"name\":\"p1\",\"base_url\":\"https://p1\",\"token\":\"tok-1\"},{\"base_url\":\"https://x\"},{\"name\":\"p2\",\"base_url\":\"https://p2\",\"enabled\":false}]}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let agents = @a2a.parse_a2a_agents(root)
  assert_eq(agents.length(), 2)
  assert_eq(agents[0].name, "p1")
  assert_eq(agents[0].token, "tok-1")
  assert_true(agents[0].enabled)
  assert_false(agents[1].enabled)
  assert_eq(agents[1].token, "")
  assert_eq(@a2a.parse_a2a_agents(Json::null()).length(), 0)
}

///|
async test "a2a：send_message 带 x-a2a-token 头" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let seen : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      let (conn, _) = server.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let request = sc.read_request() catch { _ => return }
      match request.headers.get(@http.CaseInsensitiveString("x-a2a-token")) {
        Some(value) => seen.push(value)
        None => ()
      }
      let _ = sc.read_all() catch { _ => @utf8.encode("") }
      let reply = @a2a.result_envelope(
        Json::number(1.0),
        @a2a.text_result("pong"),
      )
      let headers : Map[@http.CaseInsensitiveString, String] = Map([])
      headers[@http.CaseInsensitiveString("content-type")] = "application/json"
      sc.send_response(200, "OK", extra_headers=headers) catch { _ => return }
      sc.write(@utf8.encode(reply.stringify())) catch { _ => () }
      sc.end_response() catch { _ => () }
      sc.close()
      server.close()
    })
    @async.sleep(50)
    let reply = @a2a.send_message(
      "http://127.0.0.1:\{port}",
      "hi",
      token="secret-token",
    ) catch {
      error => fail(@a2a.A2aError::message(error))
    }
    assert_eq(reply, "pong")
  })
  assert_eq(seen.length(), 1)
  assert_eq(seen[0], "secret-token")
}
