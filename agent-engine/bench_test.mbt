///|
/// 基准：1000 条历史的上下文组装应在 100ms 内完成。
///
/// 个人服务场景下，单会话历史很少超过 1000 条；这里给一个宽松上界，
/// 主要防「组装逻辑退化成 O(n²)」。
test "基准：1000 条消息上下文组装 < 100ms" {
  let history : Array[@agent-engine.Message] = []
  for i in 0..<1000 {
    history.push(
      @agent-engine.Message::new(
        @agent-engine.User,
        "消息内容" + i.to_string(),
      ),
    )
  }
  let start = @env.now()
  let output = @agent-engine.assemble(
    @agent-engine.ContextInput::new(
      persona=[@agent-engine.Message::new(@agent-engine.System, "人格")],
      mode_prompt="模式",
      memory=[],
      history~,
      budget_tokens=100_000,
    ),
  )
  let elapsed = @env.now() - start
  println(
    "1000 条组装耗时：\{elapsed}ms，产出 \{output.messages.length()} 条，估算 \{output.tokens} tokens",
  )
  assert_true(elapsed < 100UL)
}
