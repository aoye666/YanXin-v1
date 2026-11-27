///|
test "抽取：记住句式抽 fact" {
  let facts = @memory.extract_facts("记住我喜欢猫")
  let mut has_fact = false
  for fact in facts {
    if fact.kind().to_string() == "fact" {
      has_fact = true
      assert_eq(fact.importance(), 90)
    }
  }
  assert_true(has_fact)
}

///|
test "抽取：偏好句式抽 preference" {
  let facts = @memory.extract_facts("我讨厌下雨天")
  let mut has_preference = false
  for fact in facts {
    if fact.kind().to_string() == "preference" {
      has_preference = true
    }
  }
  assert_true(has_preference)
}

///|
test "抽取：身份句式抽 profile" {
  let facts = @memory.extract_facts("我叫青名")
  let mut has_profile = false
  for fact in facts {
    if fact.kind().to_string() == "profile" {
      has_profile = true
      assert_eq(fact.importance(), 90)
    }
  }
  assert_true(has_profile)
}

///|
test "抽取：无关短句不抽" {
  let facts = @memory.extract_facts("嗯")
  assert_eq(facts.length(), 0)
}

///|
test "抽取：含时间词的长句抽 event" {
  let facts = @memory.extract_facts(
    "昨天我们一起去看了很长的电影",
  )
  let mut has_event = false
  for fact in facts {
    if fact.kind().to_string() == "event" {
      has_event = true
    }
  }
  assert_true(has_event)
}

///|
async test "写回：重复消息被去重合并" {
  let db = temp_db("writeback")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let first = @memory.write_back_message(
    db,
    bucket,
    "private",
    @memory.Private,
    "我喜欢猫",
  )
  assert_eq(first, 1)
  assert_eq(@memory.count_memories(db, bucket.id()) catch { _ => 0L }, 1L)
  // 同样的话再说一次，不应新增
  let second = @memory.write_back_message(
    db,
    bucket,
    "private",
    @memory.Private,
    "我喜欢猫",
  )
  assert_eq(second, 1)
  assert_eq(@memory.count_memories(db, bucket.id()) catch { _ => 0L }, 1L)
  db.close()
}
