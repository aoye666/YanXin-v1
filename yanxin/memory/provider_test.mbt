///|
async test "provider：默认实现走 trait 闭环" {
  let db = temp_db("provider")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let item = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "通过 trait 写入的记忆",
    "private",
    @memory.Private,
    importance=60,
  ) catch {
    _ => fail("trait 写入失败")
  }
  assert_true(item.id() > 0L)
  let recalled = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "trait 写入"),
  ) catch {
    _ => fail("trait 召回失败")
  }
  assert_true(recalled.length() >= 1)
  let listed = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("trait 列出失败")
  }
  assert_eq(listed.length(), 1)
  @memory.soft_delete_memory(db, item.id()) catch {
    _ => fail("trait 遗忘失败")
  }
  let after = @memory.list_memories(db, bucket.id()) catch {
    _ => fail("trait 列出失败")
  }
  assert_eq(after.length(), 0)
  db.close()
}

///|
async test "ReMe 导入：数组形状" {
  let db = temp_db("reme-array")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let json_text =
    #|[{"content":"ReMe 里的第一条记忆","kind":"fact","importance":80},{"content":"ReMe 里的第二条记忆"}]
  let count = @memory.import_reme_json(db, bucket, json_text) catch {
    _ => fail("导入失败")
  }
  assert_eq(count, 2)
  assert_eq(@memory.count_memories(db, bucket.id()) catch { _ => 0L }, 2L)
  let imports = @memory.list_imports(db) catch { _ => [] }
  assert_eq(imports.length(), 1)
  db.close()
}

///|
async test "ReMe 导入：对象形状 + 非法条目跳过" {
  let db = temp_db("reme-object")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let json_text =
    #|{"memories":[{"content":"对象形状里的记忆","importance":120},{"kind":"fact"},"不是对象"]}
  let count = @memory.import_reme_json(db, bucket, json_text) catch {
    _ => fail("导入失败")
  }
  assert_eq(count, 1)
  let item = @memory.list_memories(db, bucket.id()) catch { _ => [] }
  assert_eq(item.length(), 1)
  assert_eq(item[0].importance(), 100)
  db.close()
}

///|
async test "ReMe 导入：非法 JSON 报错" {
  let db = temp_db("reme-bad")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let outcome = try {
    let _ = @memory.import_reme_json(db, bucket, "not json") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  db.close()
}
