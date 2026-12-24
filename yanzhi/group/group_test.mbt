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

///|
test "group：白名单与免打扰" {
  let state = @group.ModerationState::new()
  // 白名单非空：只放行名单里的群
  let whitelist = @group.ModerationConfig::new(whitelist=["g1"])
  assert_true(@group.allow(state, whitelist, "g1", "u1", "hi", 1000.0))
  assert_false(@group.allow(state, whitelist, "g2", "u1", "hi", 1000.0))
  // 用户也在名单里同样放行
  let by_user = @group.ModerationConfig::new(whitelist=["u9"])
  assert_true(@group.allow(state, by_user, "g2", "u9", "hi", 1000.0))
  // 白名单与黑名单同时命中：黑名单优先
  let both = @group.ModerationConfig::new(whitelist=["g1"], blocklist=["g1"])
  assert_false(@group.allow(state, both, "g1", "u1", "hi", 1000.0))
  // 免打扰 22:00–06:00（跨夜），需要 dnd=true 才生效
  let dnd = @group.ModerationConfig::new(
    dnd=true,
    dnd_start_minute=22 * 60,
    dnd_end_minute=6 * 60,
  )
  assert_true(@group.in_dnd(dnd, 23 * 3_600_000.0))
  assert_true(@group.in_dnd(dnd, 2 * 3_600_000.0))
  assert_false(@group.in_dnd(dnd, 12 * 3_600_000.0))
  assert_false(@group.allow(state, dnd, "g1", "u1", "hi", 23 * 3_600_000.0))
  assert_true(@group.allow(state, dnd, "g1", "u1", "hi", 12 * 3_600_000.0))
  // 未配置免打扰：永远不在 dnd
  let plain = @group.ModerationConfig::new()
  assert_false(@group.in_dnd(plain, 23 * 3_600_000.0))
  // 配置了窗口但 dnd=false：开关关闭时不生效
  let off = @group.ModerationConfig::new(
    dnd=false,
    dnd_start_minute=22 * 60,
    dnd_end_minute=6 * 60,
  )
  assert_false(@group.in_dnd(off, 23 * 3_600_000.0))
  assert_true(@group.allow(state, off, "g1", "u1", "hi", 23 * 3_600_000.0))
}

///|
test "group：群管意图与权限判定" {
  let mute = @group.ManagementAction::mute(
    "g1",
    "u2",
    reason="刷屏",
    duration_seconds=60,
  )
  // 管理员禁言普通成员：放行，无需审批
  let admin = @group.ManagementContext::new("u1", @group.OperatorRole::admin())
  let intent = @group.plan_management_action(mute, admin)
  assert_true(intent.allowed)
  assert_eq(
    match intent.approval {
      @group.Approval::NotRequired => true
      _ => false
    },
    true,
  )
  assert_eq(intent.action.duration_seconds, 60)
  // 群主踢人：放行
  let owner = @group.ManagementContext::new("u1", @group.OperatorRole::owner())
  let kick = @group.ManagementAction::kick("g1", "u2")
  assert_true(@group.plan_management_action(kick, owner).allowed)
  // 管理员踢人：拒绝
  assert_false(@group.plan_management_action(kick, admin).allowed)
  // 普通成员做任何群管动作：拒绝
  let member = @group.ManagementContext::new(
    "u1",
    @group.OperatorRole::member(),
  )
  assert_false(@group.plan_management_action(mute, member).allowed)
  // 公告：管理员放行
  let announce = @group.ManagementAction::announce("g1", reason="公告")
  assert_true(@group.plan_management_action(announce, admin).allowed)
  // 不能对自己执行
  let self_intent = @group.plan_management_action(
    mute,
    @group.ManagementContext::new("u2", @group.OperatorRole::admin()),
  )
  assert_false(self_intent.allowed)
  // 不能对群主执行
  let target_owner = @group.ManagementContext::new(
    "u1",
    @group.OperatorRole::admin(),
    target_user_id="u2",
    target_role=@group.OperatorRole::owner(),
  )
  assert_false(@group.plan_management_action(mute, target_owner).allowed)
  // 管理员不能对管理员执行
  let target_admin = @group.ManagementContext::new(
    "u1",
    @group.OperatorRole::admin(),
    target_user_id="u2",
    target_role=@group.OperatorRole::admin(),
  )
  assert_false(@group.plan_management_action(mute, target_admin).allowed)
  // 群主可以对管理员执行
  let owner_target_admin = @group.ManagementContext::new(
    "u1",
    @group.OperatorRole::owner(),
    target_user_id="u2",
    target_role=@group.OperatorRole::admin(),
  )
  assert_true(@group.plan_management_action(mute, owner_target_admin).allowed)
  // 需要审批：放行但审批为 Required
  let pending = @group.ManagementContext::new(
    "u1",
    @group.OperatorRole::admin(),
    require_approval=true,
  )
  let pending_intent = @group.plan_management_action(mute, pending)
  assert_true(pending_intent.allowed)
  assert_eq(
    match pending_intent.approval {
      @group.Approval::Required => true
      _ => false
    },
    true,
  )
}
