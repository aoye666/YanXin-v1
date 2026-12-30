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

///|
test "Y7：群文化学习表情与短语，并可序列化往返" {
  let culture = @group.GroupCulture::new()
  culture.learn_message("绷不住了😂 [开心] :smile: 绷不住了")
  culture.learn_message("好耶[开心] 😂")
  assert_eq(culture.count_of("绷不住了"), 2)
  assert_eq(culture.count_of_emoji("😂"), 2)
  assert_eq(culture.count_of_emoji("[开心]"), 2)
  assert_eq(culture.count_of_emoji(":smile:"), 1)
  let top = culture.top_emojis(limit=2)
  assert_eq(top.length(), 2)
  // 表情与短语分开统计，表情不进短语榜
  assert_false(culture.top_phrases(limit=10).contains("😂"))
  let restored = @group.GroupCulture::from_json(culture.to_json())
  assert_eq(restored.count_of("绷不住了"), 2)
  assert_eq(restored.count_of_emoji("😂"), 2)
  assert_eq(restored.count_of_emoji("[开心]"), 2)
}

///|
test "Y7：成员画像消费 channel-gateway 群成员档案，按群隔离" {
  let profiles : Map[String, @group.MemberProfile] = Map([])
  let archive = [
    Json::object({
      "channel": Json::string("milky"),
      "group_id": Json::string("g1"),
      "platform_user_id": Json::string("u1"),
      "nickname": Json::string("小明"),
      "first_seen": Json::number(1_700_000_000.0),
      "last_seen": Json::number(1_700_000_100.0),
    }),
    Json::object({
      "channel": Json::string("milky"),
      "group_id": Json::string("g2"),
      "platform_user_id": Json::string("u1"),
      "nickname": Json::string("别群的小明"),
      "first_seen": Json::number(1_700_000_000.0),
      "last_seen": Json::number(1_700_000_200.0),
    }),
  ]
  @group.upsert_gateway_profiles(profiles, archive)
  assert_eq(profiles.length(), 2)
  let key1 = @group.group_key("milky", "g1", "u1")
  let p1 = match profiles.get(key1) {
    Some(value) => value
    None => fail("缺少 g1 成员画像")
  }
  assert_eq(p1.nickname, "小明")
  assert_eq(p1.first_seen_ms, 1_700_000_000_000.0)
  assert_eq(p1.last_seen_ms, 1_700_000_100_000.0)
  // 本地互动统计叠加在渠道档案之上，不覆盖档案昵称/时间
  p1.update(nickname="", now_ms=1_700_000_300_000.0)
  assert_eq(p1.messages, 1)
  p1.merge_gateway(archive[0])
  assert_eq(p1.nickname, "小明")
  assert_eq(p1.messages, 1)
  assert_eq(p1.last_seen_ms, 1_700_000_300_000.0)
  // 另一群的同名用户独立画像
  let p2 = match profiles.get(@group.group_key("milky", "g2", "u1")) {
    Some(value) => value
    None => fail("缺少 g2 成员画像")
  }
  assert_eq(p2.nickname, "别群的小明")
  assert_eq(p2.messages, 0)
  // 按隔离键序列化往返
  assert_true(@group.profiles_to_json(profiles).stringify().contains("别群的小明"))
  let restored = @group.MemberProfile::from_json(p1.to_json())
  match restored {
    Some(value) => {
      assert_eq(value.user_id, "u1")
      assert_eq(value.messages, 1)
      assert_eq(value.group_id, "g1")
    }
    None => fail("画像反序列化失败")
  }
}

///|
async test "Y7：群文化与成员画像写群记忆桶（按群隔离，不跨群泄漏）" {
  let host = @testkit.RecordingHost::new()
  let culture = @group.GroupCulture::new()
  culture.learn_message("绷不住了😂")
  assert_true(@group.write_culture(host.as_host(), "g1", culture))
  let profile = @group.MemberProfile::new("u1", nickname="小明", group_id="g1")
  profile.update(nickname="", now_ms=1_000.0)
  assert_true(@group.write_member(host.as_host(), "g1", profile))
  let memories = host.memories()
  assert_eq(memories.length(), 2)
  for item in memories {
    assert_true(item.stringify().contains("\"scope\":\"group\""))
    assert_true(item.stringify().contains("\"scope_id\":\"g1\""))
    assert_true(item.stringify().contains("\"visibility\":\"group\""))
    assert_true(item.stringify().contains("\"source\":\"group-plugin\""))
  }
  assert_true(memories[0].stringify().contains("绷不住了"))
  assert_true(memories[0].stringify().contains("😂"))
  assert_true(memories[1].stringify().contains("小明"))
  // 宿主失败时返回 false，不吞掉
  host.set_fail_memory_write(true)
  assert_false(@group.write_culture(host.as_host(), "g1", culture))
  assert_false(@group.write_member(host.as_host(), "g1", profile))
}

///|
async test "Y7：群聊 sidecar 消费 channel-gateway 档案并学习群文化" {
  let dir = "/tmp/yanxin-yanzhi-group-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch { _ => () }
  let socket = dir + "/group.sock"
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @sidecar.run(GroupPlugin::new(), socket) catch { _ => () }
    }, no_wait=true)
    let core = @testkit.FakeCore::connect(group, socket) catch {
      _ => fail("连不上群聊 sidecar")
    }
    let _ = core.boot(@group.build_manifest(), Json::object({})) catch {
      _ => fail("boot 失败")
    }
    let archive = core.dispatch(
      "group.member.archive",
      Json::object({
        "members": Json::array([
          Json::object({
            "channel": Json::string("milky"),
            "group_id": Json::string("g1"),
            "platform_user_id": Json::string("u1"),
            "nickname": Json::string("小明"),
            "first_seen": Json::number(1_700_000_000.0),
            "last_seen": Json::number(1_700_000_100.0),
          }),
        ]),
      }),
    ) catch {
      _ => fail("档案事件失败")
    }
    assert_true(archive.stringify().contains("\"handled\":true"))
    assert_true(core.host_call_count("host/memory.write") >= 1)
    let msg = core.dispatch(
      "group.message",
      Json::object({
        "channel": Json::string("milky"),
        "group_id": Json::string("g1"),
        "user_id": Json::string("u1"),
        "content": Json::string("绷不住了😂 [开心]"),
        "timestamp_ms": Json::number(1_700_000_300_000.0),
      }),
    ) catch {
      _ => fail("群消息事件失败")
    }
    assert_true(msg.stringify().contains("\"handled\":true"))
    let culture = core.call_tool(
      "group_culture",
      Json::object({ "group_id": Json::string("g1") }),
    ) catch {
      _ => fail("group_culture 失败")
    }
    assert_true(culture.stringify().contains("😂"))
    assert_true(culture.stringify().contains("[开心]"))
    let member = core.call_tool(
      "group_member",
      Json::object({
        "channel": Json::string("milky"),
        "group_id": Json::string("g1"),
        "user_id": Json::string("u1"),
      }),
    ) catch {
      _ => fail("group_member 失败")
    }
    assert_true(member.stringify().contains("小明"))
    assert_true(member.stringify().contains("\"messages\":1"))
    let _ = core.stop() catch { _ => Json::null() }
  })
  @fs.rmdir(dir, recursive=true) catch { _ => () }
}
