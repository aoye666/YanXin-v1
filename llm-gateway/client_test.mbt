///|
test "SSE 行解析" {
  assert_eq(@llm-gateway.parse_sse_line("data: {\"a\":1}"), Some("{\"a\":1}"))
  assert_eq(@llm-gateway.parse_sse_line(": keep-alive"), None)
  assert_eq(@llm-gateway.parse_sse_line(""), None)
  assert_eq(@llm-gateway.parse_sse_line("event: ping"), None)
}

///|
test "SSE 正文解析跳过 DONE" {
  let body =
    #|data: {"choices":[{"delta":{"content":"你"}}]}
    #|
    #|data: {"choices":[{"delta":{"content":"好"}}]}
    #|
    #|data: [DONE]
    #|
  let payloads = @llm-gateway.parse_sse_body(body)
  assert_eq(payloads.length(), 2)
}

///|
test "流式增量聚合" {
  let chunks = [
    @json.parse(
      "{\"choices\":[{\"delta\":{\"content\":\"你\"},\"finish_reason\":null}]}",
    ),
    @json.parse(
      "{\"choices\":[{\"delta\":{\"content\":\"好\"},\"finish_reason\":null}]}",
    ),
    @json.parse("{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}"),
  ]
  let deltas : Array[@llm-gateway.StreamDelta] = []
  for chunk in chunks {
    deltas.push(@llm-gateway.delta_of(chunk))
  }
  let (content, _tools, finish) = @llm-gateway.aggregate_deltas(deltas)
  assert_eq(content, "你好")
  assert_eq(finish, "stop")
}

///|
test "工具调用增量聚合" {
  let chunks = [
    @json.parse(
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"get_weather\",\"arguments\":\"\"}}]}}]}",
    ),
    @json.parse(
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{\\\"city\\\":\"}}]}}]}",
    ),
    @json.parse(
      "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"杭州\\\"}\"}}]}}]}",
    ),
  ]
  let deltas : Array[@llm-gateway.StreamDelta] = []
  for chunk in chunks {
    deltas.push(@llm-gateway.delta_of(chunk))
  }
  let (_content, tools, _finish) = @llm-gateway.aggregate_deltas(deltas)
  assert_true(tools.contains("get_weather"))
  assert_true(tools.contains("杭州"))
}
