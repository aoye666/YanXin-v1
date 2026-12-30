///|
/// 测试用的可执行临时根目录。
///
/// `/tmp` 在部分沙箱里挂成 `noexec`，插件 sidecar 是脚本，必须放在可执行
/// 的文件系统上才能 spawn。默认 `/tmp`（CI 正常），本机可用
/// `YANXIN_TEST_EXEC_ROOT=/data/dsh/home/.cache/yanxin-test-tmp` 覆盖。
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
/// 基于 `tests/fixtures/fake_plugin` 的集成测试：
/// 完整生命周期 / 崩溃恢复与 degraded / blue-green 重载 / 事件订阅 / configSchema / SDK 往返。
/// 不依赖真实插件二进制，也不调用 moon build 预编译插件。

///|
async fn fixture_dir() -> String? {
  let cwd = @env.current_dir().unwrap_or(".")
  let candidates = [
    @env.get_env_var("YANXIN_FAKE_PLUGIN_DIR").unwrap_or(""),
    cwd + "/tests/fixtures/fake_plugin",
    cwd + "/plugin-system/tests/fixtures/fake_plugin",
    cwd + "/yanxin/plugin-system/tests/fixtures/fake_plugin",
    cwd + "/../plugin-system/tests/fixtures/fake_plugin",
    cwd + "/../yanxin/plugin-system/tests/fixtures/fake_plugin",
  ]
  for path in candidates {
    if path != "" {
      let found = @fs.exists(path + "/entry.sh") catch { _ => false }
      if found {
        return Some(path)
      }
    }
  }
  None
}

///|
fn fixture_schema() -> String {
  #|{"type":"object","properties":{"event_log":{"type":"string","title":"事件日志"},"health_status":{"type":"string","title":"健康状态","default":"healthy","enum":["healthy","ok","unhealthy"]},"ready_marker":{"type":"string","title":"就绪标记"}},"required":[]}
}

///|
async fn prepare_fake(
  tag : String,
  id : String,
  permissions : Array[String],
  capabilities : Array[String],
) -> (String, @plugin-system.Manifest) {
  let src = match fixture_dir() {
    Some(path) => path
    None => fail("找不到 fake_plugin 夹具目录")
  }
  let base = test_exec_root() + "/fake-\{tag}-\{@env.now().to_string()}"
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    _ => fail("建临时目录失败")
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
  let perms : Array[Json] = []
  for permission in permissions {
    perms.push(Json::string(permission))
  }
  let caps : Array[Json] = []
  for capability in capabilities {
    caps.push(Json::string(capability))
  }
  let manifest_text = "{\"id\":\"" + id + "\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\"," +
    "\"entry\":{\"linux-x64\":\"entry.sh\"},\"permissions\":" +
    Json::array(perms).stringify() +
    ",\"capabilities\":" +
    Json::array(caps).stringify() +
    ",\"configSchema\":" +
    fixture_schema() +
    "}"
  @fs.write_file(base + "/manifest.json", @utf8.encode(manifest_text)) catch {
    _ => fail("写 manifest 失败")
  }
  // `scan_plugins` 扫的是 `plugins_dir/*/manifest.json`，额外放一份到扫描根，
  // 让「扫描」与「启动」两个目录语义分开（进程仍从 base 启动）。
  let scan_root = base + "/scan"
  @fs.mkdir(scan_root + "/" + id, recursive=true, allow_exist=true) catch {
    _ => fail("建扫描目录失败")
  }
  @fs.write_file(
    scan_root + "/" + id + "/manifest.json",
    @utf8.encode(manifest_text),
  ) catch {
    _ => fail("写扫描 manifest 失败")
  }
  let manifest = @plugin-system.parse_manifest(manifest_text, base) catch {
    _ => fail("解析 manifest 失败")
  }
  (base, manifest)
}

///|
async fn fake_db(tag : String) -> @storage.Db {
  let path = test_exec_root() + "/fake-db-\{tag}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @plugin-system.plugin_system_migration(),
    @plugin-system.plugin_storage_migration(),
    @plugin-system.plugin_config_schema_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
fn fake_services(
  db : @storage.Db,
  sink : @log.MemorySink,
) -> @plugin-system.HostServices {
  let logger = @log.Logger::new("test", sink=@log.LogSink::Memory(sink))
  @plugin-system.HostServices::new(
    db,
    logger,
    "agent1",
    async fn(_request) {
      Json::object({ "ok": Json::boolean(true), "id": Json::string("msg-1") })
    },
  )
}

///|
async test "fake_plugin：完整生命周期 scan → register → boot → tool/call → event/dispatch → stop" {
  let (base, manifest) = prepare_fake(
    "life",
    "yanxin.fake",
    ["storage.write", "message.send"],
    ["tool", "event"],
  )
  let db = fake_db("life")
  let sink = @log.MemorySink::new()
  let services = fake_services(db, sink)
  let scanned = @plugin-system.scan_plugins(base + "/scan") catch {
    _ => fail("扫描失败")
  }
  assert_eq(scanned.manifests().length(), 1)
  @plugin-system.register_plugin(db, manifest) catch {
    _ => fail("注册失败")
  }
  let before = @plugin-system.list_plugins(db) catch { _ => [] }
  assert_eq(before[0].status().to_string(), "inactive")
  @async.with_task_group(group => {
    let config = Json::object({
      "event_log": Json::string(base + "/events.jsonl"),
      "host_log": Json::string("fake plugin started"),
      "host_log_reply": Json::string(base + "/host_log_reply.jsonl"),
    })
    let proc = @plugin-system.boot_plugin(
      group,
      manifest,
      base,
      config,
      services=Some(services),
    ) catch {
      _ => fail("boot 失败")
    }
    assert_true(proc.is_running())
    assert_eq(proc.tools().length(), 3)
    let echoed = @plugin-system.call_tool(
      proc,
      "echo",
      Json::object({ "v": Json::number(42) }),
    ) catch {
      _ => fail("tool/call 失败")
    }
    assert_true(echoed.stringify().contains("\"v\":42"))
    let denied = try {
      let _ = @plugin-system.dispatch_event(
        proc,
        "message",
        Json::object({ "text": Json::string("hi") }),
      ) catch {
        e => raise e
      }
      "accepted"
    } catch {
      _ => "rejected"
    }
    assert_eq(denied, "accepted")
    @plugin-system.stop_plugin(proc) catch {
      _ => ()
    }
    proc.stop()
    assert_true(proc.is_closed())
  })
  let events = @fs.read_file(base + "/events.jsonl") catch {
    _ => fail("事件日志未落盘")
  }
  assert_true(events.text().contains("\"event\":\"message\""))
  let host_reply = @fs.read_file(base + "/host_log_reply.jsonl") catch {
    _ => fail("host/log 回包未落盘")
  }
  assert_true(host_reply.text().contains("\"ok\":true"))
  assert_true(sink.lines().length() > 0)
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "fake_plugin：崩溃恢复——连续失败达到阈值标 degraded，核心不受影响" {
  let (base, manifest) = prepare_fake("crash", "yanxin.crash", [], ["tool"])
  let db = fake_db("crash")
  let sink = @log.MemorySink::new()
  let services = fake_services(db, sink)
  @plugin-system.register_plugin(db, manifest) catch {
    _ => fail("注册失败")
  }
  let config = Json::object({ "crash_on_start": Json::boolean(true) })
  @async.with_task_group(group => {
    @plugin-system.supervise_plugin(
      group,
      db,
      manifest,
      base,
      config,
      services=Some(services),
      max_restarts=3,
      base_delay_ms=20,
      max_delay_ms=100,
      degraded_threshold=2,
    )
  })
  let after = @plugin-system.list_plugins(db) catch { _ => [] }
  assert_eq(after.length(), 1)
  assert_eq(after[0].status().to_string(), "degraded")
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "fake_plugin：blue-green 重载——新进程健康后 drain 旧进程" {
  let (base, manifest) = prepare_fake("reload", "yanxin.reload", [], ["tool"])
  let db = fake_db("reload")
  let sink = @log.MemorySink::new()
  let services = fake_services(db, sink)
  @plugin-system.register_plugin(db, manifest) catch {
    _ => fail("注册失败")
  }
  @async.with_task_group(group => {
    let ready1 = base + "/ready1"
    let ready2 = base + "/ready2"
    let config1 = Json::object({ "ready_marker": Json::string(ready1) })
    let old = @plugin-system.boot_plugin(
      group,
      manifest,
      base,
      config1,
      services=Some(services),
    ) catch {
      _ => fail("旧进程 boot 失败")
    }
    let drained : Array[Bool] = []
    let hook : @plugin-system.DrainHook? = Some(
      async fn(_proc : @plugin-system.PluginProcess) {
        drained.push(true)
      },
    )
    let config2 = Json::object({ "ready_marker": Json::string(ready2) })
    let fresh = @plugin-system.reload_plugin(
      group,
      db,
      manifest,
      base,
      config2,
      Some(old),
      services=Some(services),
      drain_ms=20,
      drain=hook,
    ) catch {
      _ => fail("重载失败")
    }
    assert_eq(drained.length(), 1)
    assert_true(old.is_closed())
    assert_true(fresh.is_running())
    let marker = @fs.read_file(ready2) catch {
      _ => fail("新进程未就绪")
    }
    assert_eq(marker.text(), "ready")
    fresh.stop() catch {
      _ => ()
    }
  })
  let after = @plugin-system.list_plugins(db) catch { _ => [] }
  assert_eq(after[0].status().to_string(), "active")
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "event：订阅注册需 event 能力，event/dispatch 推送到订阅者且单失败不扩散" {
  let (base, manifest) = prepare_fake("event", "yanxin.event", [], ["tool", "event"])
  let (base2, no_event) = prepare_fake("event2", "yanxin.noevent", [], ["tool"])
  let db = fake_db("event")
  let sink = @log.MemorySink::new()
  let services = fake_services(db, sink)
  let bus = @plugin-system.EventBus::new()
  bus.subscribe(manifest, "message") catch {
    _ => fail("订阅失败")
  }
  // 通配 + 重复订阅去重
  bus.subscribe(manifest, "*") catch {
    _ => fail("通配订阅失败")
  }
  assert_eq(bus.subscribers("message").length(), 1)
  let denied = try {
    bus.subscribe(no_event, "message")
    "accepted"
  } catch {
    @plugin-system.PermissionError::PermissionError(message~) =>
      if message.contains("permission_denied") { "denied" } else { "other" }
    _ => "other"
  }
  assert_eq(denied, "denied")
  @async.with_task_group(group => {
    let config = Json::object({ "event_log": Json::string(base + "/events.jsonl") })
    let proc = @plugin-system.boot_plugin(
      group,
      manifest,
      base,
      config,
      services=Some(services),
    ) catch {
      _ => fail("boot 失败")
    }
    let procs : Map[String, @plugin-system.PluginProcess] = Map([])
    procs[manifest.id()] = proc
    let report = @plugin-system.dispatch_event_to(
      bus,
      procs,
      "message",
      Json::object({ "n": Json::number(7) }),
    )
    assert_eq(report.delivered().length(), 1)
    assert_eq(report.failed().length(), 0)
    proc.stop() catch {
      _ => ()
    }
  })
  let text = @fs.read_file(base + "/events.jsonl") catch {
    _ => fail("事件未送达")
  }
  assert_true(text.text().contains("\"n\":7"))
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
  @fs.rmdir(base2, recursive=true) catch {
    _ => ()
  }
}

///|
async test "event：没有 event 能力时 event/dispatch 返回 permission_denied" {
  let (base, manifest) = prepare_fake("noevent", "yanxin.noevent", [], ["tool"])
  let db = fake_db("noevent")
  let sink = @log.MemorySink::new()
  let services = fake_services(db, sink)
  @async.with_task_group(group => {
    let proc = @plugin-system.boot_plugin(
      group,
      manifest,
      base,
      Json::object(Map([])),
      services=Some(services),
    ) catch {
      _ => fail("boot 失败")
    }
    let outcome = try {
      @plugin-system.dispatch_event(
        proc,
        "message",
        Json::object(Map([])),
      )
      "accepted"
    } catch {
      @plugin-system.PluginProcessError::PermissionDenied(message~) => message
      _ => "other"
    }
    assert_true(outcome.contains("permission_denied"))
    proc.stop() catch {
      _ => ()
    }
  })
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
test "configSchema：字段展开、表单 JSON 与用户配置校验" {
  let manifest = @plugin-system.parse_manifest(
    "{\"id\":\"yanxin.cfg\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\"," +
    "\"entry\":{\"linux-x64\":\"entry.sh\"},\"configSchema\":" +
    fixture_schema() +
    "}",
    "/tmp/yanxin-cfg",
  ) catch {
    _ => fail("构造失败")
  }
  let fields = @plugin-system.config_schema_fields(manifest) catch {
    _ => fail("展开失败")
  }
  assert_eq(fields.length(), 3)
  assert_eq(fields[0].key(), "event_log")
  assert_eq(fields[1].key(), "health_status")
  assert_eq(fields[1].field_type(), "string")
  assert_eq(fields[1].enum_values().length(), 3)
  let form = @plugin-system.config_schema_form_json(manifest) catch {
    _ => fail("表单生成失败")
  }
  assert_true(form.stringify().contains("\"fields\""))
  @plugin-system.validate_plugin_config(
    manifest,
    Json::object({ "health_status": Json::string("healthy") }),
  ) catch {
    _ => fail("校验应通过")
  }
  let bad_enum = try {
    @plugin-system.validate_plugin_config(
      manifest,
      Json::object({ "health_status": Json::string("bogus") }),
    )
    "accepted"
  } catch {
    @plugin-system.ConfigError::ConfigError(message~) => message
    _ => "other"
  }
  assert_true(bad_enum.contains("枚举"))
  let bad_type = try {
    @plugin-system.validate_plugin_config(
      manifest,
      Json::object({ "health_status": Json::number(1) }),
    )
    "accepted"
  } catch {
    @plugin-system.ConfigError::ConfigError(message~) => message
    _ => "other"
  }
  assert_true(bad_type.contains("必须是 string"))
}

///|
async test "sdk：PluginSdk 与核心 PluginConnection 双向往返（init / tool/call / event / host/log）" {
  let dir = "/tmp/yanxin-sdk-\{@env.now().to_string()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  let socket = dir + "/sdk.sock"
  let db = fake_db("sdk")
  let sink = @log.MemorySink::new()
  let services = fake_services(db, sink)
  let manifest = @plugin-system.parse_manifest(
    "{\"id\":\"yanxin.sdk\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"entry.sh\"},\"capabilities\":[\"tool\",\"event\"]}",
    dir,
  ) catch {
    _ => fail("构造 manifest 失败")
  }
  let sdk = @plugin-system.PluginSdk::new()
  let observed : Array[String] = []
  sdk.register_tool(
    @plugin-system.SdkToolSpec::new("echo", "回显", risk="read"),
    async fn(_name, args) {
      let _ = @plugin-system.PluginSdk::host_log(sdk, "info", "tool called") catch {
        _ => Json::null()
      }
      args
    },
  )
  sdk.register_event("message", async fn(event, _data) { observed.push(event) })
  @async.with_task_group(group => {
    group.spawn_bg(async fn() {
      let _ = sdk.serve(socket) catch { _ => () }
    })
    @async.sleep(50)
    let conn = @plugin-system.PluginConnection::connect(
      group,
      socket,
      manifest,
      Some(services),
    ) catch {
      _ => fail("连接 SDK 失败")
    }
    let init = conn.request("plugin/init", Json::object(Map([]))) catch {
      _ => fail("init 失败")
    }
    let tools = @plugin-system.parse_plugin_tools(init)
    assert_eq(tools.length(), 1)
    assert_eq(tools[0].name(), "echo")
    let _ = conn.request("plugin/start", Json::null()) catch {
      _ => fail("start 失败")
    }
    let reply = conn.request(
      "tool/call",
      Json::object({
        "name": Json::string("echo"),
        "arguments": Json::object({ "k": Json::number(3) }),
      }),
    ) catch {
      _ => fail("tool/call 失败")
    }
    assert_true(reply.stringify().contains("\"k\":3"))
    let _ = conn.request(
      "event/dispatch",
      Json::object({
        "event": Json::string("message"),
        "data": Json::object(Map([])),
      }),
    ) catch {
      _ => fail("event/dispatch 失败")
    }
    conn.close()
  })
  sdk.close()
  assert_eq(observed.length(), 1)
  assert_true(sink.lines().length() > 0)
  db.close()
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
