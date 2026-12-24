///|
async fn temp_workspace(tag : String) -> String {
  let dir = "/tmp/yanxin-tools-\{tag}-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时工作区失败")
  }
  dir
}

///|
async test "内置文件工具：读写 / 列目录 / 搜索 / 越界拒绝" {
  let dir = temp_workspace("fs")
  let sandbox = @tool-runtime.Sandbox::new(dir) catch {
    _ => fail("建沙箱失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_fs_tools(registry, sandbox)
  let write = match registry.get("write_file") {
    Some(tool) => tool
    None => fail("缺少 write_file")
  }
  let _ = write.call(
    Json::object({
      "path": Json::string("a.txt"),
      "content": Json::string("hello"),
    }),
  ) catch {
    _ => fail("write_file 失败")
  }
  let read = match registry.get("read_file") {
    Some(tool) => tool
    None => fail("缺少 read_file")
  }
  let result = read.call(Json::object({ "path": Json::string("a.txt") })) catch {
    _ => fail("read_file 失败")
  }
  assert_true(result.stringify().contains("hello"))
  let list = match registry.get("list_dir") {
    Some(tool) => tool
    None => fail("缺少 list_dir")
  }
  let listed = list.call(Json::object({ "path": Json::string(".") })) catch {
    _ => fail("list_dir 失败")
  }
  assert_true(listed.stringify().contains("a.txt"))
  let search = match registry.get("search") {
    Some(tool) => tool
    None => fail("缺少 search")
  }
  let found = search.call(Json::object({ "pattern": Json::string("a.txt") })) catch {
    _ => fail("search 失败")
  }
  assert_true(found.stringify().contains("a.txt"))
  // 越界：../etc/passwd 必须被拒绝
  let escaped = try {
    let _ = read.call(Json::object({ "path": Json::string("../etc/passwd") })) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(escaped, "rejected")
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "内置文件工具：符号链接越界工作区被拒绝，工作区内符号链接可用" {
  let base = "/tmp/yanxin-tools-symlink-\{@env.now().to_string()}"
  @fs.mkdir(base + "/ws", recursive=true, allow_exist=true) catch {
    _ => fail("建工作区失败")
  }
  let dir = base + "/ws"
  // 工作区外的秘密文件 + 工作区内一个符号链接指向它
  @fs.write_file(base + "/secret.txt", @utf8.encode("outside-secret")) catch {
    _ => fail("写外部文件失败")
  }
  @fs.write_file(dir + "/a.txt", @utf8.encode("hello")) catch {
    _ => fail("写文件失败")
  }
  @fs.symlink(target="../secret.txt", dir + "/leak.txt") catch {
    _ => fail("建越界符号链接失败")
  }
  @fs.symlink(target="a.txt", dir + "/in.txt") catch {
    _ => fail("建工作区内符号链接失败")
  }
  let sandbox = @tool-runtime.Sandbox::new(dir) catch {
    _ => fail("建沙箱失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_fs_tools(registry, sandbox)
  let read = match registry.get("read_file") {
    Some(tool) => tool
    None => fail("缺少 read_file")
  }
  let write = match registry.get("write_file") {
    Some(tool) => tool
    None => fail("缺少 write_file")
  }
  // 读：通过越界符号链接读外部文件必须被拒绝
  let read_outcome = try {
    let _ = read.call(Json::object({ "path": Json::string("leak.txt") })) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(read_outcome, "rejected")
  // 写：通过越界符号链接写外部文件也必须被拒绝，且外部文件不能被改动
  let write_outcome = try {
    let _ = write.call(
      Json::object({
        "path": Json::string("leak.txt"),
        "content": Json::string("pwned"),
      }),
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(write_outcome, "rejected")
  let secret = @fs.read_file(base + "/secret.txt") catch {
    _ => fail("读外部文件失败")
  }
  assert_eq(secret.text(), "outside-secret")
  // 工作区内的符号链接：realpath 解析后仍在围栏内，可以正常读
  let ok = read.call(Json::object({ "path": Json::string("in.txt") })) catch {
    _ => fail("读取工作区内符号链接失败")
  }
  assert_true(ok.stringify().contains("hello"))
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "内置 shell 工具：执行并捕获 stdout" {
  let dir = temp_workspace("shell")
  let sandbox = @tool-runtime.Sandbox::new(dir) catch {
    _ => fail("建沙箱失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_shell_tools(registry, sandbox)
  let shell = match registry.get("shell") {
    Some(tool) => tool
    None => fail("缺少 shell")
  }
  let result = shell.call(
    Json::object({ "cmd": Json::string("echo hello-shell") }),
  ) catch {
    _ => fail("shell 失败")
  }
  assert_true(result.stringify().contains("hello-shell"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "委派工具：memory_write / memory_recall" {
  let path = "/tmp/yanxin-tools-mem-\{@env.now()}.db"
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@memory.memory_migration()]) catch {
    _ => fail("迁移失败")
  }
  let bucket = @memory.Bucket::get_or_create(db, "agent1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_memory_tools(registry, db, bucket, @memory.Direct)
  let write = match registry.get("memory_write") {
    Some(tool) => tool
    None => fail("缺少 memory_write")
  }
  let _ = write.call(
    Json::object({
      "kind": Json::string("fact"),
      "content": Json::string("用户喜欢猫"),
      "importance": Json::number(80),
    }),
  ) catch {
    _ => fail("memory_write 失败")
  }
  let recall = match registry.get("memory_recall") {
    Some(tool) => tool
    None => fail("缺少 memory_recall")
  }
  let result = recall.call(Json::object({ "query": Json::string("猫") })) catch {
    _ => fail("memory_recall 失败")
  }
  assert_true(result.stringify().contains("用户喜欢猫"))
  db.close()
  @fs.remove(path) catch {
    _ => ()
  }
}

///|
async test "委派工具：schedule_add 落库" {
  let path = "/tmp/yanxin-tools-sched-\{@env.now()}.db"
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@scheduler.scheduler_migration()]) catch {
    _ => fail("迁移失败")
  }
  let scheduler = @scheduler.Scheduler::new(db)
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_schedule_tools(registry, scheduler)
  let add = match registry.get("schedule_add") {
    Some(tool) => tool
    None => fail("缺少 schedule_add")
  }
  let _ = add.call(
    Json::object({
      "name": Json::string("测试任务"),
      "kind": Json::string("interval"),
      "spec": Json::string("60"),
    }),
  ) catch {
    _ => fail("schedule_add 失败")
  }
  let jobs = scheduler.load() catch { _ => fail("加载任务失败") }
  assert_eq(jobs.length(), 1)
  db.close()
  @fs.remove(path) catch {
    _ => ()
  }
}

///|
test "plugin：PluginToolSpec 默认值" {
  let spec = @tool-runtime.PluginToolSpec::new("echo", "回显")
  assert_eq(spec.name, "echo")
  assert_eq(spec.risk.to_string(), "write")
  assert_eq(spec.parameters, "{}")
}

///|
test "timeout：参数缺省 30s、可覆盖、非正数回落" {
  let empty = Json::object({})
  assert_eq(@tool-runtime.arg_timeout_ms(empty), 30_000)
  let custom = Json::object({ "timeout_ms": Json::number(1500) })
  assert_eq(@tool-runtime.arg_timeout_ms(custom), 1500)
  let zero = Json::object({ "timeout_ms": Json::number(0) })
  assert_eq(@tool-runtime.arg_timeout_ms(zero), 30_000)
}

///|
async test "timeout：fs / memory / schedule / terminal 的 schema 都带 timeout_ms" {
  let dir = temp_workspace("timeout-schema")
  let sandbox = @tool-runtime.Sandbox::new(dir) catch {
    _ => fail("建沙箱失败")
  }
  let db_path = "/tmp/yanxin-tools-timeout-\{@env.now()}.db"
  let db = @storage.Db::open(db_path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @memory.memory_migration(),
    @scheduler.scheduler_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let bucket = @memory.Bucket::get_or_create(db, "agent1", @memory.Agent, "") catch {
    _ => fail("创建桶失败")
  }
  let scheduler = @scheduler.Scheduler::new(db)
  let manager = @tool-runtime.TerminalManager::new()
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_fs_tools(registry, sandbox)
  @tool-runtime.register_memory_tools(registry, db, bucket, @memory.Direct)
  @tool-runtime.register_schedule_tools(registry, scheduler)
  @tool-runtime.register_terminal_tools(registry, manager)
  let names = [
    "read_file", "write_file", "list_dir", "search", "memory_recall", "memory_write",
    "schedule_add", "terminal_spawn", "terminal_write", "terminal_read",
    "terminal_kill",
  ]
  for name in names {
    match registry.get(name) {
      Some(tool) =>
        assert_true(tool.parameters().contains("timeout_ms"))
      None => fail("缺少工具：\{name}")
    }
  }
  db.close()
  @fs.remove(db_path) catch {
    _ => ()
  }
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "timeout：shell 工具超时返回错误" {
  let dir = temp_workspace("shell-timeout")
  let sandbox = @tool-runtime.Sandbox::new(dir) catch {
    _ => fail("建沙箱失败")
  }
  let registry = @tool-runtime.ToolRegistry::new()
  @tool-runtime.register_shell_tools(registry, sandbox)
  let shell = match registry.get("shell") {
    Some(tool) => tool
    None => fail("缺少 shell")
  }
  let outcome = try {
    let _ = shell.call(
      Json::object({
        "cmd": Json::string("sleep 5"),
        "timeout_ms": Json::number(50),
      }),
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
