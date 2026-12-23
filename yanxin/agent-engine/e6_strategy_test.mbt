///|
/// E6：压缩策略 / 上下文注入器 / 重排器三个 trait 注入点与默认实现。

///|
/// 测试用策略：永远压最早的一条消息（无视阈值）。
struct FirstMessageStrategy {}

///|
impl @agent-engine.CompressionStrategy for FirstMessageStrategy with fn plan(
  _self,
  visible,
  _context_tokens,
  _threshold_tokens,
  _keep_recent,
) {
  if visible.length() < 2 {
    return None
  }
  let messages : Array[@agent-engine.Message] = [visible[0].1]
  Some(
    @agent-engine.CompressionPlan::new(visible[0].0, visible[0].0, messages),
  )
}

///|
/// 测试用策略：永远不压缩。
struct NeverStrategy {}

///|
impl @agent-engine.CompressionStrategy for NeverStrategy with fn plan(
  _self,
  _visible,
  _context_tokens,
  _threshold_tokens,
  _keep_recent,
) {
  None
}

///|
/// 测试用注入器：追加一条「群公告」system 消息。
struct NotesInjector {}

///|
impl @agent-engine.ContextInjector for NotesInjector with fn inject(
  _self,
  _input,
) {
  let notes : Array[@agent-engine.Message] = [
    @agent-engine.Message::new(@agent-engine.System, "注入：群公告"),
  ]
  notes
}

///|
/// 测试用重排器：把记忆顺序反过来。
struct ReverseReranker {}

///|
impl @agent-engine.Reranker for ReverseReranker with fn rerank(
  _self,
  messages,
) {
  let out : Array[@agent-engine.Message] = []
  let mut index = messages.length() - 1
  while index >= 0 {
    out.push(messages[index])
    index = index - 1
  }
  out
}

///|
test "E6：默认压缩策略按阈值与保留条数给出计划" {
  let visible : Array[(Int32, @agent-engine.Message)] = []
  for i in 0..<10 {
    visible.push(
      (
        i + 1,
        @agent-engine.Message::new(@agent-engine.User, "消息" + i.to_string()),
      ),
    )
  }
  let plan = @agent-engine.default_compression_plan(visible, 100, 50, 3)
  match plan {
    Some(value) => {
      assert_eq(value.from_seq, 1)
      assert_eq(value.to_seq, 7)
      assert_eq(value.messages.length(), 7)
    }
    None => fail("超阈值时应当给出压缩计划")
  }
  // 没超阈值 / 没有可压的旧消息，都不压。
  assert_true(@agent-engine.default_compression_plan(visible, 40, 50, 3) is None)
  assert_true(@agent-engine.default_compression_plan(visible, 100, 0, 3) is None)
  assert_true(
    @agent-engine.default_compression_plan(visible, 100, 50, 9) is None,
  )
}

///|
test "E6：默认策略对象与默认计划规则一致" {
  let visible : Array[(Int32, @agent-engine.Message)] = []
  for i in 0..<6 {
    visible.push(
      (i + 1, @agent-engine.Message::new(@agent-engine.User, "条目" + i.to_string())),
    )
  }
  let via_trait = @agent-engine.default_compression_strategy().plan(
    visible, 80, 40, 2,
  )
  let via_fn = @agent-engine.default_compression_plan(visible, 80, 40, 2)
  match (via_trait, via_fn) {
    (Some(a), Some(b)) => {
      assert_eq(a.from_seq, b.from_seq)
      assert_eq(a.to_seq, b.to_seq)
      assert_eq(a.messages.length(), b.messages.length())
    }
    (None, None) => ()
    _ => fail("trait 实现与默认计划不一致")
  }
}

///|
test "E6：注入器在模式提示之后、记忆之前插入 system 消息" {
  let persona = [@agent-engine.Message::new(@agent-engine.System, "人格")]
  let memory = [
    @agent-engine.Message::new(@agent-engine.System, "记忆一"),
  ]
  let injector : &@agent-engine.ContextInjector = NotesInjector::{} as &@agent-engine.ContextInjector
  let output = @agent-engine.assemble(
    @agent-engine.ContextInput::new(
      persona~,
      mode_prompt="陪伴模式",
      memory~,
      history=[],
      budget_tokens=1000,
    ),
    injector=Some(injector),
  )
  assert_eq(output.messages.length(), 4)
  assert_eq(output.messages[0].content, "人格")
  assert_eq(output.messages[1].content, "陪伴模式")
  assert_eq(output.messages[2].content, "注入：群公告")
  assert_eq(output.messages[3].content, "记忆一")
}

///|
test "E6：重排器改变记忆顺序但不改内容" {
  let memory = [
    @agent-engine.Message::new(@agent-engine.System, "甲"),
    @agent-engine.Message::new(@agent-engine.System, "乙"),
    @agent-engine.Message::new(@agent-engine.System, "丙"),
  ]
  let reranker : &@agent-engine.Reranker = ReverseReranker::{} as &@agent-engine.Reranker
  let output = @agent-engine.assemble(
    @agent-engine.ContextInput::new(
      persona=[],
      mode_prompt="",
      memory~,
      history=[],
      budget_tokens=1000,
    ),
    reranker=Some(reranker),
  )
  assert_eq(output.messages.length(), 3)
  assert_eq(output.messages[0].content, "丙")
  assert_eq(output.messages[1].content, "乙")
  assert_eq(output.messages[2].content, "甲")
  // 不传重排器时保持原顺序。
  let plain = @agent-engine.assemble(
    @agent-engine.ContextInput::new(
      persona=[],
      mode_prompt="",
      memory~,
      history=[],
      budget_tokens=1000,
    ),
  )
  assert_eq(plain.messages[0].content, "甲")
}

///|
async test "E6：run_once 的策略注入点接管压缩（返回 None 就不压）" {
  @async.with_task_group(group => {
    let bodies : Array[String] = []
    let base = start_fake_upstream(group, [(200, e3_chat_json("好"))], bodies)
    @async.sleep(100)
    let (db, path, agent, session) = e3_prepare("e6-strategy", 10, 27)
    // 预算 50：默认策略一定会触发（历史 300+ token）。
    let strategy : &@agent-engine.CompressionStrategy = NeverStrategy::{} as &@agent-engine.CompressionStrategy
    let reply = @agent-engine.run_once(
      db,
      e3_gateway(base),
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      @agent-engine.LoopConfig::new("default").with_budget(50),
      strategy=Some(strategy),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "好")
    assert_eq(bodies.length(), 1)
    let list = @agent-engine.Compression::list(db, session.id()) catch {
      _ => fail("列出压缩失败")
    }
    assert_eq(list.length(), 0)
    db.close()
    let _ = @fs.remove(path) catch { _ => () }
  })
}

///|
async test "E6：自定义策略给出计划时，loop 按计划摘要并落库" {
  @async.with_task_group(group => {
    let bodies : Array[String] = []
    let base = start_fake_upstream(
      group,
      [(200, e3_chat_json("首条摘要")), (200, e3_chat_json("好"))],
      bodies,
    )
    @async.sleep(100)
    let (db, path, agent, session) = e3_prepare("e6-plan", 10, 27)
    let strategy : &@agent-engine.CompressionStrategy = FirstMessageStrategy::{} as &@agent-engine.CompressionStrategy
    let reply = @agent-engine.run_once(
      db,
      e3_gateway(base),
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      @agent-engine.LoopConfig::new("default").with_budget(5000),
      strategy=Some(strategy),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "好")
    assert_eq(bodies.length(), 2)
    let list = @agent-engine.Compression::list(db, session.id()) catch {
      _ => fail("列出压缩失败")
    }
    assert_eq(list.length(), 1)
    assert_eq(list[0].from_seq(), 1)
    assert_eq(list[0].to_seq(), 1)
    assert_eq(list[0].summary(), "首条摘要")
    db.close()
    let _ = @fs.remove(path) catch { _ => () }
  })
}
