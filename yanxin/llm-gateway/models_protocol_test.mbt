///|
async test "list_models：google 协议走 /v1beta/models + x-goog-api-key，去前缀" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply =
    #|{"models":[{"name":"models/gemini-2.0-flash","supportedGenerationMethods":["generateContent"]},{"name":"models/embedding-001","supportedGenerationMethods":["embedContent"]}]}
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let models = @llm-gateway.list_models(
      "http://127.0.0.1:\{port}",
      "goog-key",
      protocol="google",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(models.length(), 1)
    assert_eq(models[0], "gemini-2.0-flash")
  })
  assert_eq(captured.get("path"), Some("/v1beta/models"))
  assert_eq(captured.get("x_goog_api_key"), Some("goog-key"))
  assert_eq(captured.get("auth"), Some(""))
}

///|
async test "list_models：openai-responses 协议走 Bearer + /models" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply = "{\"data\":[{\"id\":\"gpt-5\"},{\"id\":\"gpt-5-mini\"}]}"
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let models = @llm-gateway.list_models(
      "http://127.0.0.1:\{port}/v1",
      "sk-test",
      protocol="openai-responses",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(models.length(), 2)
    assert_eq(models[0], "gpt-5")
  })
  assert_eq(captured.get("path"), Some("/v1/models"))
  assert_eq(captured.get("auth"), Some("Bearer sk-test"))
}

///|
async test "list_models：gemini 别名等价 google" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply = "{\"models\":[{\"name\":\"models/gemini-2.0-pro\"}]}"
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let models = @llm-gateway.list_models(
      "http://127.0.0.1:\{port}/v1beta",
      "goog-key",
      protocol="gemini",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(models.length(), 1)
    assert_eq(models[0], "gemini-2.0-pro")
  })
  // 已带版本段不再补
  assert_eq(captured.get("path"), Some("/v1beta/models"))
}
