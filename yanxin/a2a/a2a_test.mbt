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
test "a2a：配置解析（enabled 缺省 true，跳过无名项）" {
  let root = @json.parse(
    "{\"a2a\":{\"agents\":[{\"name\":\"p1\",\"base_url\":\"https://p1\"},{\"base_url\":\"https://x\"},{\"name\":\"p2\",\"base_url\":\"https://p2\",\"enabled\":false}]}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let agents = @a2a.parse_a2a_agents(root)
  assert_eq(agents.length(), 2)
  assert_eq(agents[0].name, "p1")
  assert_true(agents[0].enabled)
  assert_false(agents[1].enabled)
  assert_eq(@a2a.parse_a2a_agents(Json::null()).length(), 0)
}
