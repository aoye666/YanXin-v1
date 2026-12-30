///|
async fn temp_dir(tag : String) -> String {
  let dir = "/tmp/yanxin-yanzhi-install-\{tag}-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => ()
  }
  dir
}

///|
async test "assemble：安装生成完整产物并 verify 通过" {
  let dir = temp_dir("full")
  let manifest = @agent.builtin_manifest()
  let report = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  assert_true(report.created.length() > 0)
  let root = @agent.agent_dir(dir)
  for name in ["AGENTS.md", "SOUL.md", "USER.md", "boot.md", "world.yml"] {
    assert_true(@fs.exists(root + "/" + name) catch { _ => false })
  }
  // 插件目录
  for plugin in manifest.plugins {
    assert_true(
      @fs.exists(dir + "/" + plugin.path + "/manifest.json") catch {
        _ => false
      },
    )
  }
  // config.yml 追加渠道骨架
  let config = @fs.read_file(dir + "/config.yml") catch {
    _ => @utf8.encode("")
  }
  let config_text = config.text() catch { _ => "" }
  assert_true(config_text.contains("channels:"))
  // verify
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  let ok = @agent.verify_ok(results)
  if !ok {
    for item in results {
      if !item.ok {
        println("FAIL " + item.name + ": " + item.detail)
      }
    }
  }
  assert_true(ok)
}

///|
async test "assemble：重复安装幂等与 --force" {
  let dir = temp_dir("idem")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch {
    _ => fail("首次安装失败")
  }
  let second = @agent.install(manifest, dir) catch {
    _ => fail("二次安装失败")
  }
  assert_eq(second.created.length(), 0)
  assert_true(second.skipped.length() > 0)
  // 改内容后 force 覆盖
  let soul = @agent.agent_dir(dir) + "/SOUL.md"
  @fs.write_file(soul, @utf8.encode("custom")) catch {
    _ => ()
  }
  let forced = @agent.install(manifest, dir, force=true) catch {
    _ => fail("force 安装失败")
  }
  assert_true(forced.created.length() > 0)
  let content = @fs.read_file(soul) catch { _ => @utf8.encode("") }
  let content_text = content.text() catch { _ => "" }
  assert_true(content_text.contains("骨架"))
}

///|
async test "assemble：config.yml 不覆盖已有内容" {
  let dir = temp_dir("config")
  @fs.write_file(
    dir + "/config.yml",
    @utf8.encode("log_level: debug\nchannels:\n  accounts: []\n"),
  ) catch {
    _ => fail("写配置失败")
  }
  let manifest = @agent.builtin_manifest()
  let report = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let content = @fs.read_file(dir + "/config.yml") catch {
    _ => @utf8.encode("")
  }
  let text = content.text() catch { _ => "" }
  assert_true(text.contains("log_level: debug"))
  assert_false(
    text.contains(
      "key_ref: milky-main        # 密钥名，真实值存 vault，不要写明文\n    # - id",
    ),
  )
  assert_true(report.skipped.contains(dir + "/config.yml"))
}

///|
async test "assemble：dry-run 不写文件" {
  let dir = temp_dir("dry")
  let manifest = @agent.builtin_manifest()
  let report = @agent.install(manifest, dir, dry_run=true) catch {
    _ => fail("dry-run 失败")
  }
  assert_true(report.dry_run)
  assert_true(report.created.length() > 0)
  assert_false(@fs.exists(@agent.agent_dir(dir)) catch { _ => true })
}

///|
async test "boot：完成后自毁并 verify 通过" {
  let dir = temp_dir("boot")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let root = @agent.agent_dir(dir)
  assert_true(@agent.needs_boot(root) catch { _ => false })
  assert_false(@agent.is_initialized(root) catch { _ => true })
  // 模拟初始化完成：写三份文件（内容无所谓），销毁 boot.md
  assert_true(@agent.destroy_boot(root) catch { _ => false })
  assert_false(@agent.needs_boot(root) catch { _ => true })
  assert_true(@agent.is_initialized(root) catch { _ => false })
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  assert_true(@agent.verify_ok(results))
}

///|
async test "verify：缺文件时报出具体原因" {
  let dir = temp_dir("empty")
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  assert_false(@agent.verify_ok(results))
  let mut found = false
  for item in results {
    if !item.ok && item.name == "persona:AGENTS.md" {
      found = true
      assert_true(item.detail.contains("缺少"))
    }
  }
  assert_true(found)
}

///|
async test "assemble：插件 manifest 可通过 plugin-system 校验" {
  let dir = temp_dir("manifest")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  for plugin in manifest.plugins {
    let marker = dir + "/" + plugin.path + "/manifest.json"
    let data = @fs.read_file(marker) catch { _ => fail("读 manifest 失败") }
    let text = data.text() catch { _ => fail("manifest 不是 UTF-8") }
    let parsed = @plugin-system.parse_manifest(text, dir + "/" + plugin.path) catch {
      _ => fail("plugin-system 不接受 " + plugin.id + " 的 manifest")
    }
    assert_eq(parsed.id(), plugin.id)
    assert_eq(parsed.api_version(), "1")
    assert_eq(parsed.plugin_type(), "native")
    assert_true(parsed.permissions().length() > 0)
    assert_true(text.contains("\"enabled\":true"))
  }
}

///|
async test "verify：manifest 损坏时报出具体原因" {
  let dir = temp_dir("badmanifest")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let marker = dir + "/plugins/world/manifest.json"
  @fs.write_file(marker, @utf8.encode("{\"id\":\"yanzhi.world\"}")) catch {
    _ => fail("写坏 manifest 失败")
  }
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  assert_false(@agent.verify_ok(results))
  let mut found = false
  for item in results {
    if !item.ok && item.name == "plugin:yanzhi.world" {
      found = true
      assert_true(item.detail.contains("manifest"))
    }
  }
  assert_true(found)
}

///|
async test "verify：world.yml 不合法时报出具体原因" {
  let dir = temp_dir("badworld")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let root = @agent.agent_dir(dir)
  @fs.write_file(root + "/world.yml", @utf8.encode("not json")) catch {
    _ => fail("写坏 world.yml 失败")
  }
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  assert_false(@agent.verify_ok(results))
  let mut found = false
  for item in results {
    if !item.ok && item.name == "world_yml" {
      found = true
      assert_true(item.detail.contains("world"))
    }
  }
  assert_true(found)
}

///|
async test "assemble：写入 Agent 记录（agents 表）" {
  let dir = temp_dir("agentrecord")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let db = @storage.Db::open(dir + "/data/yanxin.db") catch {
    _ => fail("打开研心数据库失败")
  }
  let found = @agent-engine.Agent::find(db, "yanzhi") catch {
    _ => fail("查询 Agent 失败")
  }
  match found {
    Some(agent) => {
      assert_eq(agent.name(), "研志")
      assert_eq(agent.persona_dir(), @agent.agent_dir(dir))
    }
    None => fail("没有写入 Agent 记录")
  }
  db.close()
}

///|
test "package：未知模式被拒绝" {
  let json =
    #|{"id":"x","version":"0.1.0","apiVersion":"1","modes":["companion","nope"],"plugins":[{"id":"p","path":"plugins/p"}]}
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
async test "boot：初始化完成后重装自动销毁 boot.md（Z5）" {
  let dir = temp_dir("bootauto")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let root = @agent.agent_dir(dir)
  // 模拟用户完成初始化：三份人格文件 + 完成标记
  for name in ["AGENTS.md", "SOUL.md", "USER.md"] {
    @fs.write_file(root + "/" + name, @utf8.encode("done")) catch {
      _ => ()
    }
  }
  @fs.write_file(root + "/.boot_done", @utf8.encode("initialized\n")) catch {
    _ => fail("写完成标记失败")
  }
  assert_true(@fs.exists(root + "/boot.md") catch { _ => false })
  // 重装时：初始化已完成，boot.md 应被销毁
  let second = @agent.install(manifest, dir) catch { _ => fail("重装失败") }
  assert_false(@fs.exists(root + "/boot.md") catch { _ => true })
  assert_true(@agent.boot_completed(root) catch { _ => false })
  assert_false(@agent.write_boot(root) catch { _ => true })
  assert_true(second.skipped.contains(root + "/boot.md"))
  // verify 仍通过
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  assert_true(@agent.verify_ok(results))
}

///|
async test "Y2/Y9：安装写入控制台页面、世界页 iframe 与研心预设整合包" {
  let dir = temp_dir("pages")
  let manifest = @agent.builtin_manifest()
  let _ = @agent.install(manifest, dir) catch { _ => fail("安装失败") }
  let preset_pages = dir + "/plugins/yanzhi.preset/console_pages"
  for pair in @preset.console_pages() {
    assert_true(@fs.exists(preset_pages + "/" + pair.0) catch { _ => false })
  }
  assert_true(
    @fs.exists(dir + "/plugins/yanzhi.world/ui/world.html") catch {
      _ => false
    },
  )
  assert_true(
    @fs.exists(dir + "/plugins/yanzhi.world/ui/world.js") catch {
      _ => false
    },
  )
  let bundle_data = @fs.read_file(
    dir + "/plugins/yanzhi.preset/bundle.json",
  ) catch {
    _ => fail("缺少 bundle.json")
  }
  let bundle = @json.parse(bundle_data.text() catch {
    _ => fail("bundle.json 非 UTF-8")
  }) catch {
    _ => fail("bundle.json 非法 JSON")
  }
  assert_eq(@sidecar.json_string_array(bundle, "modes").length(), 4)
  assert_eq(@sidecar.json_string_array(bundle, "plugins").length(), 5)
  // 世界页清单与安装文件、world manifest 三处一致
  let world_manifest = @fs.read_file(
    dir + "/plugins/world/manifest.json",
  ) catch {
    _ => fail("缺少 world manifest")
  }
  assert_true(
    (world_manifest.text() catch { _ => "" }).contains("ui/world.html"),
  )
  let results = @agent.verify(dir) catch { _ => fail("verify 失败") }
  assert_true(@agent.verify_ok(results))
}

///|
test "Z5：世界模板与渠道骨架拆分为独立文件" {
  let world = @agent.world_template_json()
  assert_true(world.stringify().contains("小研的房间"))
  assert_eq(world.stringify(), @preset.default_world_template().stringify())
  let yaml = @agent.channel_seed_yaml()
  assert_true(yaml.contains("channels:"))
  assert_eq(yaml, @preset.channel_seed_yaml())
}
