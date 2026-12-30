///|
/// T5（按 token 截断复用 agent-engine）与 T7（execute 对齐 gate / workspace / 沙箱校验）测试。

///|
async test "T5：execute_gated 超 token 上限时复用 agent-engine.truncate_tool_result" {
  let ws = "/tmp/yanxin-t5-ws-\{@env.now().to_string()}"
  @fs.mkdir(ws, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("big", "大结果", @tool-runtime.Read, async fn(_args) {
      @tool-runtime.ok_result(Json::string("x".repeat(1000)))
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
  let result = @tool-runtime.execute_gated(
    registry,
    gate,
    "big",
    Json::object(Map([])),
    ws,
    max_result_tokens=50,
  ) catch {
    _ => fail("执行失败")
  }
  let text = result.stringify()
  assert_true(text.contains("\"truncated\":true"))
  assert_true(text.contains("\"original_tokens\""))
  assert_true(text.contains("…[truncated]"))
  let direct = @tool-runtime.truncate_json(
    @tool-runtime.ok_result(Json::string("x".repeat(1000))),
    100,
  )
  assert_true(direct.stringify().contains("\"original_tokens\""))
  @fs.rmdir(ws, recursive=true) catch {
    _ => ()
  }
}

///|
async test "T7：ApprovalGate 拒绝 NeedsApproval 与 Deny，授信后放行并留审计" {
  let ws = "/tmp/yanxin-t7-gate-\{@env.now().to_string()}"
  @fs.mkdir(ws, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  let dir = "/tmp/yanxin-t7-audit-\{@env.now().to_string()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("建审计目录失败")
  }
  let log = @audit.AuditLog::new(dir + "/audit.jsonl")
  let registry = @tool-runtime.ToolRegistry::new()
  let executed : Array[Bool] = []
  registry.register(
    @tool-runtime.Tool::new("danger", "危险工具", @tool-runtime.Dangerous, async fn(_args) {
      executed.push(true)
      @tool-runtime.ok_result(Json::null())
    }),
  ) catch {
    _ => fail("注册失败")
  }
  registry.register(
    @tool-runtime.Tool::new("write", "写工具", @tool-runtime.Write, async fn(_args) {
      executed.push(true)
      @tool-runtime.ok_result(Json::null())
    }),
  ) catch {
    _ => fail("注册失败")
  }
  let sink = @tool-runtime.audit_sink(log)
  // Normal 模式下 Dangerous → NeedsApproval（没有确认通道就不能执行）
  let needs = try {
    let _ = @tool-runtime.execute_gated(
      registry,
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      "danger",
      Json::object(Map([])),
      ws,
      audit=sink,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @tool-runtime.ToolError::ToolError(message~) => message
    _ => "other"
  }
  assert_true(needs.contains("needs_approval"))
  // Deny 模式下 Write → Deny
  let denied = try {
    let _ = @tool-runtime.execute_gated(
      registry,
      @agent-engine.ApprovalGate::new(@agent-engine.Deny),
      "write",
      Json::object(Map([])),
      ws,
      audit=sink,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @tool-runtime.ToolError::ToolError(message~) => message
    _ => "other"
  }
  assert_true(denied.contains("permission_denied"))
  assert_eq(executed.length(), 0)
  // trust_all 放行
  let trusted = @agent-engine.ApprovalGate::new(@agent-engine.Normal).trust_all()
  let ok = @tool-runtime.execute_gated(
    registry,
    trusted,
    "danger",
    Json::object(Map([])),
    ws,
    audit=sink,
  ) catch {
    _ => fail("授信放行失败")
  }
  assert_true(ok.stringify().contains("\"ok\":true"))
  assert_eq(executed.length(), 1)
  let text = log.read_all()
  assert_true(text.contains("\"decision\":\"needs_approval\""))
  assert_true(text.contains("\"decision\":\"deny\""))
  assert_eq(log.verify(), None)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
  @fs.rmdir(ws, recursive=true) catch {
    _ => ()
  }
}

///|
async test "T7：沙箱校验拒绝越界路径参数，工作区内放行" {
  let ws = "/tmp/yanxin-t7-sandbox-\{@env.now().to_string()}"
  @fs.mkdir(ws, recursive=true, allow_exist=true) catch {
    _ => fail("建工作区失败")
  }
  @fs.write_file(ws + "/ok.txt", @utf8.encode("hello")) catch {
    _ => fail("写文件失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  let sandbox = @tool-runtime.Sandbox::new(ws) catch {
    _ => fail("建沙箱失败")
  }
  @tool-runtime.register_fs_tools(registry, sandbox)
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
  let escape = try {
    let _ = @tool-runtime.execute_gated(
      registry,
      gate,
      "read_file",
      Json::object({ "path": Json::string("../etc/passwd") }),
      ws,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @tool-runtime.ToolError::ToolError(message~) => message
    _ => "other"
  }
  assert_true(escape.contains("sandbox_violation"))
  let good = @tool-runtime.execute_gated(
    registry,
    gate,
    "read_file",
    Json::object({ "path": Json::string("ok.txt") }),
    ws,
  ) catch {
    _ => fail("工作区内读取失败")
  }
  assert_true(good.stringify().contains("hello"))
  // workspace 不存在也要在沙箱校验步失败
  let bad_ws = try {
    let _ = @tool-runtime.execute_gated(
      registry,
      gate,
      "read_file",
      Json::object({ "path": Json::string("ok.txt") }),
      "/tmp/yanxin-missing-ws-\{@env.now().to_string()}",
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @tool-runtime.ToolError::ToolError(message~) => message
    _ => "other"
  }
  assert_true(bad_ws.contains("sandbox_violation"))
  @fs.rmdir(ws, recursive=true) catch {
    _ => ()
  }
}

///|
async test "T7：旧 execute 调用点兼容，可选 gate / workspace 渐进迁移" {
  let ws = "/tmp/yanxin-t7-compat-\{@env.now().to_string()}"
  @fs.mkdir(ws, recursive=true, allow_exist=true) catch {
    _ => fail("建工作区失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  registry.register(
    @tool-runtime.Tool::new("echo", "回显", @tool-runtime.Write, async fn(args) {
      @tool-runtime.ok_result(args)
    }),
  ) catch {
    _ => fail("注册失败")
  }
  // 旧签名（4 个位置参数）不改
  let legacy = @tool-runtime.execute(
    registry,
    "echo",
    Json::object({ "a": Json::number(1) }),
    fn(_name, _risk) { true },
  ) catch {
    _ => fail("旧入口失败")
  }
  assert_true(legacy.stringify().contains("\"a\":1"))
  // 加 gate / workspace 标签参数后生效
  let blocked = try {
    let _ = @tool-runtime.execute(
      registry,
      "echo",
      Json::object(Map([])),
      fn(_name, _risk) { true },
      gate=@agent-engine.ApprovalGate::new(@agent-engine.Deny),
      workspace=ws,
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @tool-runtime.ToolError::ToolError(message~) => message
    _ => "other"
  }
  assert_true(blocked.contains("permission_denied"))
  @fs.rmdir(ws, recursive=true) catch {
    _ => ()
  }
}

///|
test "T7：风险等级映射与未知插件风险按 dangerous 处理" {
  assert_true(@tool-runtime.engine_risk(@tool-runtime.Read) is @agent-engine.Read)
  assert_true(@tool-runtime.engine_risk(@tool-runtime.Write) is @agent-engine.Write)
  assert_true(@tool-runtime.engine_risk(@tool-runtime.Dangerous) is @agent-engine.Dangerous)
  assert_true(@tool-runtime.risk_of_plugin_risk("read") is @tool-runtime.Read)
  assert_true(@tool-runtime.risk_of_plugin_risk("write") is @tool-runtime.Write)
  assert_true(@tool-runtime.risk_of_plugin_risk("dangerous") is @tool-runtime.Dangerous)
  assert_true(@tool-runtime.risk_of_plugin_risk("unknown") is @tool-runtime.Dangerous)
}
