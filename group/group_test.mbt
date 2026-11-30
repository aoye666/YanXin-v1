///|
test "group：触发判定" {
  let config = @group.TriggerConfig::new(
    keywords=["小研", "在吗"],
    random_percent=20,
  )
  assert_true(@group.should_reply(config, "随便说说", true, 1))
  assert_true(@group.should_reply(config, "小研在吗", false, 99))
  assert_true(@group.should_reply(config, "随便说说", false, 5))
  assert_false(@group.should_reply(config, "随便说说", false, 95))
}

///|
test "group：群文化与成员画像" {
  let culture = @group.GroupCulture::new()
  culture.learn("绷不住了")
  culture.learn("绷不住了")
  culture.learn("好耶")
  assert_eq(culture.count_of("绷不住了"), 2)
  let top = culture.top_phrases(limit=1)
  assert_eq(top.length(), 1)
  assert_eq(top[0], "绷不住了")
  let member = @group.MemberProfile::new("u1", nickname="小明")
  member.update(nickname="", now_ms=1000.0)
  member.update(nickname="小明2", now_ms=2000.0)
  assert_eq(member.messages, 2)
  assert_eq(member.nickname, "小明2")
}

///|
test "group：防刷屏" {
  let config = @group.ModerationConfig::new(cooldown_ms=3000.0, hourly_limit=2)
  let state = @group.ModerationState::new()
  assert_true(@group.allow(state, config, "g1", "u1", "hi", 1000.0))
  @group.record_reply(state, "g1", "u1", "hi", 1000.0)
  // 冷却
  assert_false(@group.allow(state, config, "g1", "u1", "hi2", 2000.0))
  assert_true(@group.allow(state, config, "g1", "u1", "hi2", 5000.0))
  @group.record_reply(state, "g1", "u1", "hi2", 5000.0)
  // 重复内容
  assert_false(@group.allow(state, config, "g1", "u1", "hi2", 9000.0))
  // 每小时上限（已 2 次）
  assert_false(@group.allow(state, config, "g1", "u2", "new", 9000.0))
  // 黑名单
  let blocked = @group.ModerationConfig::new(blocklist=["u9"])
  assert_false(@group.allow(state, blocked, "g1", "u9", "hi", 10000.0))
}
