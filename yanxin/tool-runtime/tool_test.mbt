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
  let base = "/tmp/yanxin-tool-ws-\{@env.now().to_string()}"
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
  let base = "/tmp/yanxin-tool-ws2-\{@env.now().to_string()}"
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
