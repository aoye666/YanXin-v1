///|
test "package：版本解析与约束" {
  assert_eq(@agent.parse_version("1.2.3"), Some((1, 2, 3)))
  assert_eq(@agent.parse_version("1.2"), None)
  assert_eq(@agent.parse_version("x.y.z"), None)
  assert_eq(
    @agent.compare_version("0.2.0", "0.1.9") catch {
      _ => fail("比较失败")
    },
    1,
  )
  assert_eq(
    @agent.compare_version("0.1.0", "0.1.0") catch {
      _ => fail("比较失败")
    },
    0,
  )
  assert_eq(
    @agent.compare_version("0.0.9", "0.1.0") catch {
      _ => fail("比较失败")
    },
    -1,
  )
  assert_true(
    @agent.satisfies("0.1.0", ">=0.1.0") catch {
      _ => fail("约束失败")
    },
  )
  assert_false(
    @agent.satisfies("0.0.9", ">=0.1.0") catch {
      _ => fail("约束失败")
    },
  )
}

///|
test "package：清单解析与校验" {
  let json =
    #|{"id":"yanzhi","name":"研志","version":"0.1.0","apiVersion":"1","requires":{"yanxin":">=0.1.0"},"modes":["companion","work","group","world"],"plugins":[{"id":"yanzhi.world","path":"plugins/world","enabled":true}],"world":{"template":"default","tickSeconds":60},"persona":{"skeletonOnly":true}}
  let manifest = @agent.parse_manifest(
    @json.parse(json) catch {
      _ => fail("解析失败")
    },
  ) catch {
    _ => fail("解析清单失败")
  }
  assert_eq(manifest.id, "yanzhi")
  assert_eq(manifest.plugins.length(), 1)
  assert_eq(manifest.tick_seconds, 60)
  assert_true(manifest.persona_skeleton_only)
  @agent.validate_manifest(manifest, "0.1.0") catch {
    _ => fail("校验失败")
  }
  // 版本不满足
  let bad = try {
    @agent.validate_manifest(manifest, "0.0.1") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(bad, "rejected")
}

///|
test "package：只允许骨架人格" {
  let json =
    #|{"id":"x","version":"0.1.0","apiVersion":"1","modes":["companion"],"plugins":[{"id":"p","path":"plugins/p"}],"persona":{"skeletonOnly":false}}
  let manifest = @agent.parse_manifest(
    @json.parse(json) catch {
      _ => fail("解析失败")
    },
  ) catch {
    _ => fail("解析清单失败")
  }
  let outcome = try {
    @agent.validate_manifest(manifest, "0.1.0") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "templates：人格骨架无默认人格" {
  let files = @agent.persona_files()
  assert_eq(files.length(), 3)
  for pair in files {
    assert_false(pair.1.contains("小研会"))
    assert_true(pair.1.contains("骨架"))
  }
  let boot = @agent.boot_content()
  assert_true(boot.contains("boot.md"))
  assert_true(boot.contains("删除"))
  assert_false(boot.contains("小研是"))
}

///|
test "templates：渠道骨架无明文密钥" {
  let yaml = @agent.channel_seed_yaml()
  assert_true(yaml.contains("channels:"))
  assert_true(yaml.contains("key_ref"))
  assert_false(yaml.contains("token:"))
  assert_false(yaml.contains("password:"))
}

///|
test "templates：世界模板含地点与实体" {
  let world = @agent.world_template_json()
  let text = world.stringify()
  assert_true(text.contains("小研的房间"))
  assert_true(text.contains("庭院"))
  assert_true(text.contains("团子"))
}
