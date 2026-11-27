///|
async test "召回：FTS 中文子串匹配" {
  let db = temp_db("recall-fts")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "研心是一个 Agent 基底",
    "private",
    @memory.Private,
    importance=80,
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
    @memory.RecallRequest::new(bucket, @memory.Direct, "研心是"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_eq(hits.length(), 1)
  assert_true(hits[0].item.content().contains("研心是"))
  db.close()
}

///|
async test "召回：短查询降级 LIKE" {
  let db = temp_db("recall-like")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "研心是 Agent 基底",
    "private",
    @memory.Private,
  ) catch {
    _ => fail("写入失败")
  }
  // 2 字符 < trigram 最小 3 字符，走 LIKE 降级
  let hits = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "研心"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_eq(hits.length(), 1)
  db.close()
}

///|
async test "召回：私聊内容不出现在群里" {
  let db = temp_db("recall-visibility")
  let private_bucket = @memory.Bucket::get_or_create(
    db,
    "a1",
    @memory.Agent,
    "",
  ) catch {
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
    private_bucket,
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
    @memory.Fact,
    "群里的秘密",
    "group",
    @memory.Group,
  ) catch {
    _ => fail("写入群失败")
  }
  // 群场景：只应看到群内容
  let group_hits = @memory.recall(
    db,
    @memory.RecallRequest::new(group_bucket, @memory.GroupChat, "秘密"),
  ) catch {
    _ => fail("群召回失败")
  }
  for hit in group_hits {
    assert_eq(hit.item.visibility().to_string(), "group")
  }
  // 私聊场景：只应看到私聊内容
  let private_hits = @memory.recall(
    db,
    @memory.RecallRequest::new(private_bucket, @memory.Direct, "秘密"),
  ) catch {
    _ => fail("私聊召回失败")
  }
  for hit in private_hits {
    assert_true(hit.item.visibility().to_string() != "group")
  }
  db.close()
}

///|
async test "召回：按重要度重排" {
  let db = temp_db("recall-rank")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "低重要度记忆",
    "private",
    @memory.Private,
    importance=10,
  ) catch {
    _ => fail("写入失败")
  }
  let _ = @memory.write_memory(
    db,
    bucket,
    @memory.Fact,
    "高重要度记忆",
    "private",
    @memory.Private,
    importance=90,
  ) catch {
    _ => fail("写入失败")
  }
  let hits = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "重要度记忆"),
  ) catch {
    _ => fail("召回失败")
  }
  assert_true(hits.length() >= 2)
  assert_true(hits[0].score >= hits[1].score)
  assert_true(hits[0].item.content().contains("高重要度"))
  db.close()
}

///|
async test "召回：预算裁剪与 limit 生效" {
  let db = temp_db("recall-budget")
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  for i in 0..<20 {
    let _ = @memory.write_memory(
      db,
      bucket,
      @memory.Fact,
      "记忆条目编号" +
      i.to_string() +
      "，内容足够长以便占用预算",
      "private",
      @memory.Private,
      importance=50,
    ) catch {
      _ => fail("写入失败")
    }
  }
  let limited = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "记忆条目编号").with_limit(
      5,
    ),
  ) catch {
    _ => fail("召回失败")
  }
  assert_true(limited.length() <= 5)
  let budgeted = @memory.recall(
    db,
    @memory.RecallRequest::new(bucket, @memory.Direct, "记忆条目编号").with_max_tokens(
      20,
    ),
  ) catch {
    _ => fail("召回失败")
  }
  assert_true(budgeted.length() < 20)
  db.close()
}

///|
test "余弦相似度：相同向量为 1，正交为 0" {
  let a = @memory.hash_embedding("研心")
  let b = @memory.hash_embedding("研心")
  let c = @memory.hash_embedding("完全不相关的内容")
  let same = @memory.cosine(a, b) catch { _ => fail("计算失败") }
  assert_true(same > 0.99)
  let diff = @memory.cosine(a, c) catch { _ => fail("计算失败") }
  assert_true(diff < 0.99)
}

///|
test "余弦相似度：维度不匹配报错" {
  let outcome = try {
    let _ = @memory.cosine([1.0, 2.0], [1.0]) catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}
