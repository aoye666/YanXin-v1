///|
async fn temp_dir(tag : String) -> String {
  let dir = "/tmp/yanzhi-install-\{tag}-\{@env.now()}"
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
