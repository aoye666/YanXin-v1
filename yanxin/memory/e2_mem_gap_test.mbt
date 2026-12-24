///|
/// M3 / M4 / M5 / M6 / M7 的测试。
/// 临时文件统一 /tmp/yanxin-engine2-* 前缀，测试结束删掉。

///|
async fn e2_db(name : String) -> (@storage.Db, String) {
  let path = "/tmp/yanxin-engine2-mem-\{name}-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@memory.memory_migration()]) catch {
    _ => fail("迁移失败")
  }
  (db, path)
}

///|
async test "M3：本群 → 私聊只放行 owner 相关事实" {
  let (db, path) = e2_db("m3")
  let agent_bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建私聊桶失败")
  }
  let group_bucket = @memory.Bucket::get_or_create(
    db,
    "a1",
    @memory.Group,
    "g1",
  ) catch {
    _ => fail("创建群桶失败")
  }
  let _ = @memory.write_memory(
    db,
    agent_bucket,
    @memory.Fact,
    "私聊里的秘密",
    "private",
    @memory.Private,
  ) catch {
    _ => fail("写入私聊失败")
  }
  let _ = @memory.write_memory(
    db,
    group_bucket,
    @memory.Profile,
    "阿澈是群主，喜欢猫",
    "group",
    @memory.Group,
  ) catch {
    _ => fail("写入群档案失败")
  }
  let _ = @memory.write_memory(
    db,
    group_bucket,
    @memory.Fact,
    "群里昨天聊了天气",
    "group",
    @memory.Group,
  ) catch {
    _ => fail("写入群事实失败")
  }
  // 非 owner 的私聊：群事实一条都看不到。
  let plain = @memory.recall(
    db,
    @memory.RecallRequest::new(agent_bucket, @memory.Direct, "阿澈"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_eq(plain.length(), 0)
  // owner 私聊 + 指定本群桶：成员档案（Profile）可跨场景，群事实（Fact）不行。
  let owner_request = @memory.RecallRequest::new(
    agent_bucket,
    @memory.Direct,
    "阿澈",
  ).with_owner_channel(is_owner=true, groups=[group_bucket])
  let hits = @memory.recall(db, owner_request) catch {
    _ => fail("召回失败")
  }
  assert_eq(hits.length(), 1)
  assert_eq(hits[0].item.content(), "阿澈是群主，喜欢猫")
  // Event 类群事实（哪怕内容是 owner 说的）也不跨场景。
  let event_bucket = @memory.Bucket::get_or_create(
    db,
    "a1",
    @memory.Group,
    "g2",
  ) catch {
    _ => fail("创建群桶失败")
  }
  let _ = @memory.write_memory(
    db,
    event_bucket,
    @memory.Event,
    "群主昨天说天气好",
    "group",
    @memory.Group,
  ) catch {
    _ => fail("写入群事件失败")
  }
  let event_request = @memory.RecallRequest::new(
    agent_bucket,
    @memory.Direct,
    "天气",
  ).with_owner_channel(is_owner=true, groups=[event_bucket])
  let event_hits = @memory.recall(db, event_request) catch {
    _ => fail("召回失败")
  }
  assert_eq(event_hits.length(), 0)
  // 群聊场景照常看到群档案。
  let group_hits = @memory.recall(
    db,
    @memory.RecallRequest::new(group_bucket, @memory.GroupChat, "阿澈"),
  ) catch {
    _ => fail("群召回失败")
  }
  assert_eq(group_hits.length(), 1)
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
test "M4：查询改写拆出关键词 / 实体" {
  // 规则化改写（不引分词模型）：只按「疑问词 / 虚词 / 标点」切段。
  // 「阿澈喜欢」是连续片段，没有词典就切不出「阿澈」+「喜欢」；
  // 这里断言规则化真能做到的契约（去虚词、去标点、片段可用于检索）。
  let terms = @memory.rewrite_query("阿澈喜欢什么？")
  assert_eq(terms.length(), 1)
  assert_eq(terms[0], "阿澈喜欢")
  // 有标点分隔时能真的拆成两段
  let split = @memory.rewrite_query("阿澈，喜欢什么？")
  assert_eq(split.length(), 2)
  assert_eq(split[0], "阿澈")
  assert_eq(split[1], "喜欢")
  let reminder = @memory.rewrite_query("还记得我喜欢猫吗")
  assert_eq(reminder.length(), 1)
  assert_eq(reminder[0], "喜欢猫")
  // 全是虚词时不至于把整句丢掉。
  let fallback = @memory.rewrite_query("是什么")
  assert_eq(fallback.length(), 1)
  // 空串：返回空数组，召回直接不命中。
  assert_eq(@memory.rewrite_query("").length(), 0)
}

///|
async test "M4：整句问法也能召回（改写后走 LIKE 降级）" {
  let (db, path) = e2_db("m4")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "阿澈喜欢猫",
    "private",
    @memory.Private,
  ) catch {
    _ => fail("写入失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "研志跑在研心上",
    "private",
    @memory.Private,
  ) catch {
    _ => fail("写入失败")
  }
  let hits = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "阿澈喜欢什么？"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_eq(hits.length(), 1)
  assert_eq(hits[0].item.content(), "阿澈喜欢猫")
  // 原句精确匹配仍然优先：这条查询的 FTS 原句命中，不走改写。
  let exact = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "研志跑在"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_eq(exact.length(), 1)
  assert_eq(exact[0].item.content(), "研志跑在研心上")
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "M5：ReMe Markdown 导入（段落类型 + 行内类型前缀）" {
  let (db, path) = e2_db("m5")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let markdown =
    #|# 记忆库
    #|
    #|- [profile] 阿澈是群主，喜欢猫
    #|- 研心是一个 Agent 基底
    #|
    #|## 偏好
    #|- 用户喜欢深夜聊天
    #|
    #|## 事件
    #|- 上周五群主和阿澈吵架了
    #|
    #|其它说明文字不该被当成记忆
    #|```
    #|- 代码块里的不要
    #|```
    #|
  let count = @memory.import_reme_markdown(db, bucket, markdown) catch {
    _ => fail("导入失败")
  }
  assert_eq(count, 4)
  let items = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("列出记忆失败")
  }
  assert_eq(items.length(), 4)
  let kinds : Array[String] = []
  for item in items {
    kinds.push(item.kind().to_string())
    assert_eq(item.source_ref(), "reme:markdown")
  }
  assert_true(kinds.contains("profile"))
  assert_true(kinds.contains("fact"))
  assert_true(kinds.contains("preference"))
  assert_true(kinds.contains("event"))
  let imports = @memory.list_imports(db) catch {
    _ => fail("列出导入失败")
  }
  assert_eq(imports.length(), 1)
  assert_eq(imports[0].2, 4)
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "M6：MemoryBackend 召回支持场景（群桶经 trait 能搜到）" {
  let (db, path) = e2_db("m6")
  let group_bucket = @memory.Bucket::get_or_create(
    db,
    "a1",
    @memory.Group,
    "g1",
  ) catch {
    _ => fail("创建群桶失败")
  }
  let _ = @memory.write_memory(
    db,
    group_bucket,
    @memory.Fact,
    "群里的秘密",
    "group",
    @memory.Group,
  ) catch {
    _ => fail("写入失败")
  }
  let backend = @memory.sqlite_backend(db)
  // 群聊场景：Group 可见记忆能搜到。
  let group_items = backend.recall_scene(
    group_bucket,
    "秘密",
    10,
    @memory.GroupChat,
  ) catch {
    _ => fail("trait 群召回失败")
  }
  assert_eq(group_items.length(), 1)
  // 私聊场景：同一桶里的 Group 可见记忆搜不到。
  let direct_items = backend.recall_scene(
    group_bucket,
    "秘密",
    10,
    @memory.Direct,
  ) catch {
    _ => fail("trait 私聊召回失败")
  }
  assert_eq(direct_items.length(), 0)
  // 旧的 recall（无场景参数）保持 Direct 语义，不偷偷改行为。
  let legacy = backend.recall(group_bucket, "秘密", 10) catch {
    _ => fail("trait 召回失败")
  }
  assert_eq(legacy.length(), 0)
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "M7：写回 source_ref 用真实会话来源" {
  let (db, path) = e2_db("m7-ref")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let result = @memory.write_back_turn(
    db,
    bucket,
    "private",
    @memory.Private,
    "我喜欢猫",
    session_id="s9",
    seq=4,
  )
  assert_eq(result.written(), 1)
  assert_eq(result.failed(), 0)
  let items = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("列出记忆失败")
  }
  assert_eq(items.length(), 1)
  assert_eq(items[0].source_ref(), "session:s9#seq:4")
  // 显式 source_ref 优先；没有 session 也没有 source_ref 时保持空串。
  let explicit = @memory.write_back_turn(
    db,
    bucket,
    "private",
    @memory.Private,
    "我讨厌下雨",
    source_ref="manual:1",
    session_id="s9",
    seq=5,
  )
  assert_eq(explicit.written(), 1)
  let after = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("列出记忆失败")
  }
  let mut found = false
  for item in after {
    if item.content().contains("我讨厌下雨") {
      found = true
      assert_eq(item.source_ref(), "manual:1")
    }
  }
  assert_true(found)
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "M7：写回失败记日志（只记元数据）且支持重试" {
  let (db, path) = e2_db("m7-log")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  // 把 memories 表删掉，制造写回失败。
  db.exec("DROP TABLE memories") catch {
    _ => fail("删表失败")
  }
  let sink = @log.MemorySink::new()
  let logger = @log.Logger::new("memory-test", sink=@log.LogSink::Memory(sink))
  let result = @memory.write_back_turn_logged(
    db,
    logger,
    bucket,
    "private",
    @memory.Private,
    "我喜欢猫",
    retries=1,
  )
  assert_eq(result.written(), 0)
  assert_true(result.failed() > 0)
  assert_true(result.errors().length() > 0)
  let lines = sink.lines()
  assert_true(lines.length() >= 1)
  let mut joined = ""
  for line in lines {
    joined = joined + line + "\n"
  }
  assert_true(joined.contains("memory_write_back_failed"))
  assert_true(joined.contains("bucket_id"))
  // 日志里不落用户消息正文。
  assert_false(joined.contains("我喜欢猫"))
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
/// M8：关掉 FTS 与向量时仍能靠关键词拆分召回；Console 可见性与 World 同档。
async test "M8：FTS/向量降级关键词召回 + Console 可见性" {
  let (db, path) = e2_db("m8")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "阿澈喜欢猫",
    "private",
    @memory.Console,
  ) catch {
    _ => fail("写入失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "研志跑在研心上",
    "private",
    @memory.Private,
  ) catch {
    _ => fail("写入失败")
  }
  // 关掉 FTS 与向量，整句问法也应经 rewrite_query 拆词命中
  let request = @memory.RecallRequest::new(
      bucket,
      @memory.Direct,
      "阿澈，喜欢什么？",
    )
    .with_fts(enabled=false)
    .with_vector(enabled=false)
  let hits = @memory.recall(db, request) catch {
    _ => fail("降级召回失败")
  }
  assert_eq(hits.length(), 1)
  assert_true(hits[0].item.content().contains("阿澈喜欢猫"))
  // Console 可见性字符串往返（Visibility 未实现 Debug，比较 to_string）
  assert_eq(@memory.Visibility::to_string(@memory.Console), "console")
  let parsed = @memory.Visibility::from_string("console") catch {
    _ => @memory.Private
  }
  assert_eq(@memory.Visibility::to_string(parsed), "console")
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}
