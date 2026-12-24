///|
test "registry：注册 / 查找 / 重名 / 卸载" {
  let registry = @tool-runtime.ToolRegistry::new()
  let tool = @tool-runtime.Tool::new(
    "echo",
    "原样返回",
    @tool-runtime.Read,
    async fn(args) { @tool-runtime.ok_result(args) },
  )
  registry.register(tool) catch {
    _ => fail("注册失败")
  }
  assert_true(registry.has("echo"))
  assert_eq(registry.count(), 1)
  assert_true(registry.get("echo") is Some(_))
  let outcome = try {
    registry.register(tool) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  registry.unregister("echo")
  assert_false(registry.has("echo"))
  assert_eq(registry.count(), 0)
}

///|
async test "sandbox：工作区内的相对路径可解析" {
  let base = "/tmp/yanxin-tools-ws-\{@env.now().to_string()}"
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    _ => fail("建工作区失败")
  }
  @fs.write_file(base + "/a.txt", @utf8.encode("hi")) catch {
    _ => fail("写文件失败")
  }
  let sandbox = @tool-runtime.Sandbox::new(base) catch {
    _ => fail("建沙箱失败")
  }
  let resolved = sandbox.resolve("a.txt") catch { _ => fail("解析失败") }
  assert_true(resolved.ends_with("a.txt"))
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "sandbox：.. 越界被拒绝" {
  let base = "/tmp/yanxin-tools-ws2-\{@env.now().to_string()}"
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    _ => fail("建工作区失败")
  }
  let sandbox = @tool-runtime.Sandbox::new(base) catch {
    _ => fail("建沙箱失败")
  }
  let outcome = try {
    let _ = sandbox.resolve("../etc/passwd") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  // 绝对路径越界
  let outcome2 = try {
    let _ = sandbox.resolve("/etc/passwd") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome2, "rejected")
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "executor：未知工具报错" {
  let registry = @tool-runtime.ToolRegistry::new()
  let outcome = try {
    let _ = @tool-runtime.execute(registry, "nope", Json::null(), fn(
      _name,
      _risk,
    ) {
      true
    }) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
async test "executor：审批拒绝时不执行" {
  let registry = @tool-runtime.ToolRegistry::new()
  let executed : Array[Bool] = []
  registry.register(
    @tool-runtime.Tool::new("danger", "危险工具", @tool-runtime.Dangerous, async fn(
      args,
    ) {
      executed.push(true)
      @tool-runtime.ok_result(args)
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let outcome = try {
    let _ = @tool-runtime.execute(registry, "danger", Json::null(), fn(
      _name,
      _risk,
    ) {
      false
    }) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  assert_eq(executed.length(), 0)
}

///|
async test "executor：结果超限被截断" {
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("big", "大结果", @tool-runtime.Read, async fn(
      args,
    ) {
      @tool-runtime.ok_result(Json::string("x".repeat(1000)))
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let result = @tool-runtime.execute(
    registry,
    "big",
    Json::null(),
    fn(_name, _risk) { true },
    max_result_chars=100,
  ) catch {
    _ => fail("执行失败")
  }
  assert_true(result.stringify().contains("truncated"))
}

///|
async test "executor：审计 sink 接入 foundation/audit，成功与被拒都留痕" {
  let dir = "/tmp/yanxin-tools-audit-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时目录失败")
  }
  let log = @audit.AuditLog::new(dir + "/audit.jsonl")
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("echo", "回显", @tool-runtime.Read, async fn(args) {
      @tool-runtime.ok_result(args)
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let audit = @tool-runtime.audit_sink(log)
  let result = @tool-runtime.execute(
    registry,
    "echo",
    Json::object({ "x": Json::number(1) }),
    fn(_name, _risk) { true },
    audit=audit,
  ) catch {
    _ => fail("执行失败")
  }
  assert_true(result.stringify().contains("\"x\":1"))
  // 审批拒绝：不执行，但同样记一条审计
  let denied = try {
    let _ = @tool-runtime.execute(
      registry,
      "echo",
      Json::null(),
      fn(_name, _risk) { false },
      audit=audit,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(denied, "rejected")
  let text = log.read_all()
  assert_true(text.contains("\"tool\":\"echo\""))
  assert_true(text.contains("\"ok\":true"))
  assert_true(text.contains("permission_denied"))
  // 哈希链完整，且每条事件都有独立的审计记录
  assert_eq(log.verify(), None)
  assert_true(text.contains("\"seq\":2"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "executor：超时返回结构化错误并记审计" {
  let dir = "/tmp/yanxin-tools-timeout-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时目录失败")
  }
  let log = @audit.AuditLog::new(dir + "/audit.jsonl")
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("slow", "慢工具", @tool-runtime.Read, async fn(_args) {
      @async.sleep(1000)
      @tool-runtime.ok_result(Json::null())
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let outcome = try {
    let _ = @tool-runtime.execute(
      registry,
      "slow",
      Json::null(),
      fn(_name, _risk) { true },
      timeout_ms=50,
      audit=@tool-runtime.audit_sink(log),
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  let text = log.read_all()
  assert_true(text.contains("\"error\":\"timeout\""))
  assert_true(text.contains("\"tool\":\"slow\""))
  assert_eq(log.verify(), None)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "executor：execute_audited 超时返回错误并写审计（ok:false / timeout）" {
  let dir = "/tmp/yanxin-tools-audited-timeout-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时目录失败")
  }
  let log = @audit.AuditLog::new(dir + "/audit.jsonl")
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("slow", "慢工具", @tool-runtime.Read, async fn(
      _args,
    ) {
      @async.sleep(1000)
      @tool-runtime.ok_result(Json::null())
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let outcome = try {
    let _ = @tool-runtime.execute_audited(
      registry,
      "slow",
      Json::null(),
      fn(_name, _risk) { true },
      log,
      timeout_ms=50,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  let text = log.read_all()
  assert_true(text.contains("\"tool\":\"slow\""))
  assert_true(text.contains("\"error\":\"timeout\""))
  assert_true(text.contains("\"ok\":false"))
  // 哈希链完整
  assert_eq(log.verify(), None)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "executor：execute_audited 一次调用写审计" {
  let dir = "/tmp/yanxin-tools-audited-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时目录失败")
  }
  let log = @audit.AuditLog::new(dir + "/audit.jsonl")
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("echo", "回显", @tool-runtime.Read, async fn(args) {
      @tool-runtime.ok_result(args)
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let _ = @tool-runtime.execute_audited(
    registry,
    "echo",
    Json::object({ "v": Json::string("ok") }),
    fn(_name, _risk) { true },
    log,
  ) catch {
    _ => fail("执行失败")
  }
  let text = log.read_all()
  assert_true(text.contains("\"tool\":\"echo\""))
  assert_true(text.contains("\"ok\":true"))
  assert_eq(log.verify(), None)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
