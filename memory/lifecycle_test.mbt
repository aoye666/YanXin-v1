///|
async test "衰减：重要度按比例下调，有下限" {
  let db = temp_db("decay")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let item = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "一条会衰减的记忆",
    "private",
    @memory.Private,
    importance=100,
  ) catch {
    _ => fail("写入失败")
  }
  let adjusted = @memory.decay_importance(db, bucket.id(), decay_rate=0.5) catch {
    _ => fail("衰减失败")
  }
  assert_eq(adjusted, 1)
  let loaded = @memory.get_memory(db, item.id()) catch { _ => None }
  match loaded {
    Some(value) => assert_eq(value.importance(), 50)
    None => fail("记忆不存在")
  }
  // 再衰减到下限
  let _ = @memory.decay_importance(db, bucket.id(), decay_rate=0.01) catch {
    _ => fail("衰减失败")
  }
  let clamped = @memory.get_memory(db, item.id()) catch { _ => None }
  match clamped {
    Some(value) => assert_eq(value.importance(), 10)
    None => fail("记忆不存在")
  }
  db.close()
}

///|
async test "硬删：彻底移除且 FTS 不可召回" {
  let db = temp_db("purge")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let item = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "要被彻底删除的记忆内容",
    "private",
    @memory.Private,
  ) catch {
    _ => fail("写入失败")
  }
  @memory.purge_memory(db, item.id()) catch {
    _ => fail("硬删失败")
  }
  let loaded = @memory.get_memory(db, item.id()) catch { _ => None }
  assert_true(loaded is None)
  let hits = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "彻底删除"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_eq(hits.length(), 0)
  db.close()
}
