///|
/// 单元测试：IPC JSON-RPC 编解码往返与单条消息 8MB 上限（纯逻辑，不起 socket）。
test "unit：IPC 编解码往返与消息上限" {
  let request = @ipc.encode_request(7, "ping", Json::string("hi"))
  match @ipc.decode(request) {
    Some(@ipc.Message::Request(id~, method_name~, params~)) => {
      assert_eq(id, 7)
      assert_eq(method_name, "ping")
      assert_eq(params, Json::string("hi"))
    }
    _ => fail("request 解码失败")
  }
  let event = @ipc.encode_event("tick", Json::number(1.0))
  match @ipc.decode(event) {
    Some(@ipc.Message::Event(event~, data~)) => {
      assert_eq(event, "tick")
      assert_eq(data, Json::number(1.0))
    }
    _ => fail("event 解码失败")
  }
  let response = @ipc.encode_response(9, Json::number(42.0))
  match @ipc.decode(response) {
    Some(@ipc.Message::Response(id~, result~, error~)) => {
      assert_eq(id, 9)
      assert_eq(result, Json::number(42.0))
      assert_eq(error, "")
    }
    _ => fail("response 解码失败")
  }
  assert_true(@ipc.within_limit("{}"))
  assert_false(
    @ipc.within_limit("x".repeat(@ipc.MAX_MESSAGE_BYTES + 1)),
  )
}

///|
/// 单元测试：日志脱敏（JSON 键值与文本凭据形态）。
test "unit：日志脱敏隐藏密钥与敏感键" {
  let payload = Json::object({
    "api_key": Json::string("sk-real-secret"),
    "nested": Json::object({ "password": Json::string("hunter2") }),
    "items": Json::array([Json::object({ "token": Json::string("t0ken") })]),
    "safe": Json::string("visible"),
  })
  let masked = @log.redact_json(payload).stringify()
  assert_false(masked.contains("sk-real-secret"))
  assert_false(masked.contains("hunter2"))
  assert_false(masked.contains("t0ken"))
  assert_true(masked.contains("visible"))
  let text = "key=sk-abcdef123456 token=Bearer abcdef123456 done"
  let redacted = @log.redact_text(text)
  assert_false(redacted.contains("sk-abcdef123456"))
  assert_false(redacted.contains("Bearer abcdef123456"))
  assert_true(redacted.contains("done"))
}
