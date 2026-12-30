///|
/// P5：插件工具与统一注册表 / agent-engine 接线点的集成测试。

///|
/// 同 `plugin-system/fake_plugin_test.mbt`：`/tmp` 可能挂成 `noexec`，
/// 插件 sidecar 必须放在可执行的临时根上。
fn test_exec_root() -> String {
  match @env.get_env_var("YANXIN_TEST_EXEC_ROOT") {
    Some(path) if path != "" => path
    _ =>
      match @env.get_env_var("TMPDIR") {
        Some(path) if path != "" => path
        _ => "/tmp"
      }
  }
}

///|
async fn plugin_fixture_dir() -> String? {
  let cwd = @env.current_dir().unwrap_or(".")
  let candidates = [
    cwd + "/../plugin-system/tests/fixtures/fake_plugin",
    cwd + "/plugin-system/tests/fixtures/fake_plugin",
    cwd + "/yanxin/plugin-system/tests/fixtures/fake_plugin",
    cwd + "/../yanxin/plugin-system/tests/fixtures/fake_plugin",
    cwd + "/tests/fixtures/fake_plugin",
  ]
  for path in candidates {
    let found = @fs.exists(path + "/entry.sh") catch { _ => false }
    if found {
      return Some(path)
    }
  }
  None
}

///|
async test "P5：插件工具注册进统一注册表，经 execute_gated 调用后卸载" {
  let src = match plugin_fixture_dir() {
    Some(path) => path
    None => fail("找不到 fake_plugin 夹具目录")
  }
  let base = test_exec_root() + "/p5-\{@env.now().to_string()}"
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  for name in ["entry.sh", "fake_plugin.py"] {
    let text = @fs.read_file(src + "/" + name) catch {
      _ => fail("读夹具失败：\{name}")
    }
    @fs.write_file(base + "/" + name, @utf8.encode(text.text())) catch {
      _ => fail("写夹具失败：\{name}")
    }
    @fs.chmod(base + "/" + name, 0o755) catch {
      _ => fail("chmod 失败：\{name}")
    }
  }
  let manifest_text = #|{"id":"yanxin.p5","version":"0.1.0","apiVersion":"1","type":"native","entry":{"linux-x64":"entry.sh"},"capabilities":["tool","event"]}
  @fs.write_file(base + "/manifest.json", @utf8.encode(manifest_text)) catch {
    _ => fail("写 manifest 失败")
  }
  let manifest = @plugin-system.parse_manifest(manifest_text, base) catch {
    _ => fail("解析 manifest 失败")
  }
  let db_path = test_exec_root() + "/p5-db-\{@env.now().to_string()}.db"
  let db = @storage.Db::open(db_path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @plugin-system.plugin_system_migration(),
    @plugin-system.plugin_storage_migration(),
    @plugin-system.plugin_config_schema_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let services = @plugin-system.HostServices::new(
    db,
    @log.Logger::new("test", sink=@log.LogSink::Memory(@log.MemorySink::new())),
    "agent1",
    async fn(_request) { Json::null() },
  )
  @async.with_task_group(group => {
    let proc = @plugin-system.boot_plugin(
      group,
      manifest,
      base,
      Json::object(Map([])),
      services=Some(services),
    ) catch {
      _ => fail("boot 插件失败")
    }
    let registry = @tool-runtime.ToolRegistry::new()
    let count = @tool-runtime.register_plugin_process(registry, proc)
    assert_eq(count, 3)
    assert_true(registry.has("plugin.yanxin.p5.echo"))
    let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
    let result = @tool-runtime.execute_gated(
      registry,
      gate,
      "plugin.yanxin.p5.echo",
      Json::object({ "hello": Json::string("world") }),
      base,
    ) catch {
      _ => fail("调用插件工具失败")
    }
    assert_true(result.stringify().contains("\"hello\":\"world\""))
    let specs = @tool-runtime.plugin_tool_specs(proc)
    @tool-runtime.unregister_plugin_tool_names(registry, proc.manifest().id(), specs)
    assert_false(registry.has("plugin.yanxin.p5.echo"))
    proc.stop() catch {
      _ => ()
    }
  })
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
  let _ = @fs.remove(db_path) catch { _ => () }
}

///|
test "P5：插件工具声明的 risk 映射，未知按 dangerous" {
  assert_true(@tool-runtime.risk_of_plugin_risk("read") is @tool-runtime.Read)
  assert_true(@tool-runtime.risk_of_plugin_risk("write") is @tool-runtime.Write)
  assert_true(@tool-runtime.risk_of_plugin_risk("dangerous") is @tool-runtime.Dangerous)
  assert_true(@tool-runtime.risk_of_plugin_risk("") is @tool-runtime.Dangerous)
}
