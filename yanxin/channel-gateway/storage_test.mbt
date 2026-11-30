///|
async fn temp_db(tag : String) -> @storage.Db {
  let path = "/tmp/yanxin-channel-\{tag}-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@channel-gateway.channel_migration()]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
async test "registry：账号增删改查" {
  let db = temp_db("registry")
  let registry = @channel-gateway.AccountRegistry::new(db)
  let account = @channel-gateway.ChannelAccount::new(
    "qq-main",
    "milky",
    "yanzhi-main",
    endpoint="ws://127.0.0.1:3001",
    key_ref="milky-main",
  )
  registry.save(account) catch {
    _ => fail("保存失败")
  }
  let loaded = registry.get("qq-main") catch { _ => fail("查询失败") }
  match loaded {
    Some(value) => {
      assert_eq(value.protocol, "milky")
      assert_eq(value.key_ref, "milky-main")
      assert_true(value.enabled)
      assert_eq(
        value.capability().level_of("group_admin").to_string(),
        "supported",
      )
    }
    None => fail("账号不存在")
  }
  let accounts = registry.list() catch { _ => fail("列表失败") }
  assert_eq(accounts.length(), 1)
  registry.set_enabled("qq-main", false) catch {
    _ => fail("禁用失败")
  }
  let disabled = registry.get("qq-main") catch { _ => fail("查询失败") }
  match disabled {
    Some(value) => assert_false(value.enabled)
    None => fail("账号不存在")
  }
  registry.delete("qq-main") catch {
    _ => fail("删除失败")
  }
  let gone = registry.get("qq-main") catch { _ => fail("查询失败") }
  assert_true(gone is None)
  db.close()
}

///|
async test "identity：owner 多平台绑定" {
  let db = temp_db("identity")
  let registry = @channel-gateway.IdentityRegistry::new(db)
  registry.bind_owner("milky", "10001") catch {
    _ => fail("绑定失败")
  }
  registry.bind_owner("qq-official", "openid-1") catch {
    _ => fail("绑定失败")
  }
  assert_true(
    registry.is_owner("milky", "10001") catch {
      _ => fail("查询失败")
    },
  )
  assert_true(
    registry.is_owner("qq-official", "openid-1") catch {
      _ => fail("查询失败")
    },
  )
  assert_false(
    registry.is_owner("milky", "99999") catch {
      _ => fail("查询失败")
    },
  )
  let owners = registry.list_owners() catch { _ => fail("列表失败") }
  assert_eq(owners.length(), 2)
  db.close()
}

///|
async test "identity：群成员不跨群合并" {
  let db = temp_db("members")
  let registry = @channel-gateway.IdentityRegistry::new(db)
  registry.upsert_group_member("milky", "group-1", "10001", nickname="小明") catch {
    _ => fail("建档失败")
  }
  registry.upsert_group_member(
    "milky",
    "group-2",
    "10001",
    nickname="另一个群的小明",
  ) catch {
    _ => fail("建档失败")
  }
  let group1 = registry.list_group_members("milky", "group-1") catch {
    _ => fail("查询失败")
  }
  let group2 = registry.list_group_members("milky", "group-2") catch {
    _ => fail("查询失败")
  }
  assert_eq(group1.length(), 1)
  assert_eq(group2.length(), 1)
  assert_eq(group1[0].nickname, "小明")
  assert_eq(group2[0].nickname, "另一个群的小明")
  registry.upsert_group_member("milky", "group-1", "10001", nickname="小明2") catch {
    _ => fail("更新失败")
  }
  let updated = registry.get_group_member("milky", "group-1", "10001") catch {
    _ => fail("查询失败")
  }
  match updated {
    Some(value) => assert_eq(value.nickname, "小明2")
    None => fail("成员不存在")
  }
  db.close()
}

///|
test "router：默认 Agent + 按群覆盖" {
  let router = @channel-gateway.Router::new("yanzhi-main")
  router.add_rule(
    @channel-gateway.RouteRule::new("group", "20001", "yanzhi-group"),
  )
  assert_eq(router.resolve(@channel-gateway.Group, "20001"), "yanzhi-group")
  assert_eq(router.resolve(@channel-gateway.Group, "20002"), "yanzhi-main")
  assert_eq(router.resolve(@channel-gateway.Private, "20001"), "yanzhi-main")
}

///|
test "router：从 JSON 配置构造" {
  let config =
    #|{"default_agent":"a","rules":[{"kind":"group","target_id":"1","agent":"b"}]}
  let parsed = @json.parse(config) catch { _ => fail("解析失败") }
  let router = @channel-gateway.Router::from_json(parsed) catch {
    _ => fail("构造失败")
  }
  assert_eq(router.resolve(@channel-gateway.Group, "1"), "b")
  assert_eq(router.resolve(@channel-gateway.Group, "2"), "a")
}
