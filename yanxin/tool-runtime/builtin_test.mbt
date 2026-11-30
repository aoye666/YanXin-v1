///|
async fn temp_workspace(tag : String) -> String {
  let dir = "/tmp/yanxin-tool-\{tag}-\{@env.now()}"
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
  let path = "/tmp/yanxin-tool-mem-\{@env.now()}.db"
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
  let path = "/tmp/yanxin-tool-sched-\{@env.now()}.db"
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
