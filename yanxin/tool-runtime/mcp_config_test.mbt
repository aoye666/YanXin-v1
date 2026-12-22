///|
test "mcp 配置解析：stdio / http / 默认值" {
  let root = @json.parse(
    "{\"mcp\":{\"servers\":[{\"name\":\"fs\",\"command\":\"npx\",\"args\":[\"-y\",\"x\"]},{\"name\":\"web\",\"url\":\"https://h/mcp\",\"risk\":\"write\",\"headers\":{\"Authorization\":\"Bearer t\"}},{\"command\":\"skip-me\"}]}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let servers = @tool-runtime.parse_mcp_servers(root)
  assert_eq(servers.length(), 2)
  assert_eq(servers[0].name, "fs")
  assert_eq(servers[0].transport, "stdio")
  assert_eq(servers[0].args.length(), 2)
  assert_true(servers[0].enabled)
  assert_eq(servers[1].transport, "http")
  assert_eq(servers[1].risk, "write")
  assert_eq(servers[1].headers.length(), 1)
  assert_eq(@tool-runtime.parse_mcp_servers(Json::null()).length(), 0)
}

///|
test "mcp 配置回显不带 header 值" {
  let root = @json.parse(
    "{\"mcp\":{\"servers\":[{\"name\":\"web\",\"url\":\"https://h/mcp\",\"headers\":{\"Authorization\":\"Bearer secret\"}}]}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let servers = @tool-runtime.parse_mcp_servers(root)
  let shown = @tool-runtime.mcp_server_to_json(servers[0]).stringify()
  assert_true(shown.contains("Authorization"))
  assert_false(shown.contains("secret"))
}
