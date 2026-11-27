///|
async fn temp_db(name : String) -> @storage.Db {
  let path = "/tmp/yanxin-mem-\{name}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@memory.memory_migration()]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
async test "迁移：五张表 + FTS5 虚拟表" {
  let db = temp_db("schema")
  let tables = db.query_rows(
    "SELECT name FROM sqlite_master WHERE type IN ('table','view') ORDER BY name",
  ) catch {
    _ => fail("查询表失败")
  }
  let names : Array[String] = []
  for row in tables {
    names.push(row.get_text(0))
  }
  for
    expected in [
      "memory_buckets", "memories", "memories_fts", "memory_embeddings", "memory_imports",
    ] {
    assert_true(names.contains(expected))
  }
  db.close()
}

///|
async test "桶：同 scope 复用、不同群隔离" {
  let db = temp_db("bucket")
  let g1 = @memory.Bucket::get_or_create(db, "a1", @memory.Group, "g1") catch {
    _ => fail("创建桶失败")
  }
  let g1_again = @memory.Bucket::get_or_create(db, "a1", @memory.Group, "g1") catch {
    _ => fail("复用桶失败")
  }
  assert_eq(g1.id(), g1_again.id())
  let g2 = @memory.Bucket::get_or_create(db, "a1", @memory.Group, "g2") catch {
    _ => fail("创建第二个桶失败")
  }
  assert_true(g1.id() != g2.id())
  // Agent 桶不需要 scope_id
  let agent = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建 Agent 桶失败")
  }
  assert_eq(agent.scope().to_string(), "agent")
  // group 桶缺 scope_id 应报错
  let outcome = try {
    let _ = @memory.Bucket::get_or_create(db, "a1", @memory.Group, "") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  db.close()
}

///|
async test "记忆 CRUD：写入 → 读取 → 列表 → 软删" {
  let db = temp_db("crud")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Group, "g1") catch {
    _ => fail("创建桶失败")
  }
  let item = @memory.write_memory(
    db,
    bucket,
    @memory.Preference,
    "群主喜欢猫",
    "group",
    @memory.Group,
    importance=80,
    source_ref="msg-1",
  ) catch {
    _ => fail("写入记忆失败")
  }
  assert_true(item.id() > 0L)
  assert_eq(item.content(), "群主喜欢猫")
  assert_eq(item.importance(), 80)
  assert_eq(item.kind().to_string(), "preference")
  let loaded = @memory.get_memory(db, item.id()) catch {
    _ => fail("读取记忆失败")
  }
  match loaded {
    Some(value) => assert_eq(value.content(), "群主喜欢猫")
    None => fail("记忆不存在")
  }
  assert_eq(@memory.count_memories(db, bucket.id()) catch { _ => 0L }, 1L)
  let list = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("列出记忆失败")
  }
  assert_eq(list.length(), 1)
  @memory.soft_delete_memory(db, item.id()) catch {
    _ => fail("删除记忆失败")
  }
  assert_eq(@memory.count_memories(db, bucket.id()) catch { _ => 0L }, 0L)
  // 软删后仍可按 id 查到（审计）
  let deleted = @memory.get_memory(db, item.id()) catch { _ => None }
  assert_true(deleted is Some(_))
  db.close()
}

///|
async test "记忆：内容为空或重要度越界被拒绝" {
  let db = temp_db("validate")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let empty = try {
    let _ = @memory.write_memory(
      db,
      bucket,
      @memory.Fact,
      "",
      "private",
      @memory.Private,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(empty, "rejected")
  let too_big = try {
    let _ = @memory.write_memory(
      db,
      bucket,
      @memory.Fact,
      "x",
      "private",
      @memory.Private,
      importance=101,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(too_big, "rejected")
  db.close()
}
