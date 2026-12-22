///|
/// memory 范围的临时库（`/tmp/yanxin-engine-*`，用例结束即删）。
async fn engine_memory_db(name : String) -> (@storage.Db, String) {
  let path = "/tmp/yanxin-engine-mem-\{name}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@memory.memory_migration()]) catch {
    _ => fail("迁移失败")
  }
  (db, path)
}

///|
/// M1：写入时自动落 embedding，关闭 FTS 后仍能走向量召回。
async test "M1：向量召回已接线（关闭 FTS 也能命中）" {
  let (db, path) = engine_memory_db("vector-recall")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "群主喜欢猫",
    "private",
    @memory.Private,
    importance=80,
  ) catch {
    _ => fail("写入失败")
  }
  let vectors = @memory.load_embeddings(
    db,
    @memory.default_embedding_model,
  ) catch {
    _ => fail("读向量失败")
  }
  assert_eq(vectors.length(), 1)
  let hits = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "群主喜欢猫")
    .with_fts(enabled=false)
    .with_vector_min_score(0.0),
  ) catch {
    _ => fail("召回失败")
  }
  assert_true(hits.length() > 0)
  let mut vector_hit = false
  for hit in hits {
    if hit.source.to_string() == "vector" {
      vector_hit = true
    }
  }
  assert_true(vector_hit)
  db.close()
  @fs.remove(path) catch { _ => () }
}

///|
/// M2：写回一轮对话时带上 assistant 文本与 source_ref（可溯源）。
async test "M2：write_back_turn 写入 source_ref，助手复述不重复记" {
  let (db, path) = engine_memory_db("write-back-turn")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let result = @memory.write_back_turn(
    db,
    bucket,
    "private",
    @memory.Private,
    "我喜欢猫",
    assistant_text="嗯，我喜欢猫",
    source_ref="session:s1#seq:3",
  )
  assert_eq(result.written(), 1)
  assert_eq(result.failed(), 0)
  let items = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("列出记忆失败")
  }
  assert_eq(items.length(), 1)
  assert_eq(items[0].source_ref(), "session:s1#seq:3")
  // 再来一轮同样的用户句：应去重合并，不新增。
  let again = @memory.write_back_turn(
    db,
    bucket,
    "private",
    @memory.Private,
    "我喜欢猫",
    assistant_text="",
    source_ref="session:s1#seq:9",
  )
  assert_eq(again.written(), 0)
  assert_eq(again.merged(), 1)
  let after = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("列出记忆失败")
  }
  assert_eq(after.length(), 1)
  db.close()
  @fs.remove(path) catch { _ => () }
}
