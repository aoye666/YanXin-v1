///|
/// 构造一个带指定权限与能力的 manifest（默认能力为空）。
fn host_manifest(
  permissions : Array[String],
  capabilities~ : Array[String] = [],
  id~ : String = "a.b",
) -> @plugin-system.Manifest raise {
  let text = "{\"id\":\"" + id + "\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\"," +
    "\"entry\":{\"linux-x64\":\"bin/x\"},\"permissions\":[" +
    permissions.map(fn(p) { "\"" + p + "\"" }).join(",") +
    "],\"capabilities\":[" +
    capabilities.map(fn(c) { "\"" + c + "\"" }).join(",") +
    "]}"
  @plugin-system.parse_manifest(text, "/tmp/yanxin-tools-plugin")
}

///|
/// 一个接好内存日志与「全部拒绝发消息」的宿主服务。
async fn host_services(
  tag : String,
  agent_id~ : String = "agent1",
) -> (@plugin-system.HostServices, @log.MemorySink, @storage.Db) {
  let path = "/tmp/yanxin-tools-host-\{tag}-\{@env.now()}.db"
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @plugin-system.plugin_system_migration(),
    @plugin-system.plugin_storage_migration(),
    @plugin-system.plugin_config_schema_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let sink = @log.MemorySink::new()
  let logger = @log.Logger::new("test", sink=@log.LogSink::Memory(sink))
  let services = @plugin-system.HostServices::new(
    db,
    logger,
    agent_id,
    async fn(_request) {
      Json::object({ "ok": Json::boolean(false), "denied": Json::string("未接通道") })
    },
  )
  (services, sink, db)
}

///|
fn reply_error(reply : @plugin-system.HostReply) -> String raise {
  match reply {
    @plugin-system.HostReply::Error(message) => message
    @plugin-system.HostReply::Result(value) =>
      fail("预期被拒绝，却拿到结果：\{value.stringify()}")
  }
}

///|
fn reply_result(reply : @plugin-system.HostReply) -> Json raise {
  match reply {
    @plugin-system.HostReply::Result(value) => value
    @plugin-system.HostReply::Error(message) => fail("预期成功，却报错：\{message}")
  }
}

///|
async test "host：未声明的权限一律 permission_denied" {
  let (services, _sink, db) = host_services("perm")
  let manifest = host_manifest(["storage.write"]) catch {
    _ => fail("构造失败")
  }
  let denied = async fn(method_name : String) {
    let reply = @plugin-system.handle_host_request(
      manifest, services, method_name, Json::object({}),
    )
    let message = reply_error(reply)
    assert_true(message.contains("permission_denied"))
  }
  denied("host/message.send")
  denied("host/memory.recall")
  denied("host/memory.write")
  denied("host/root.exec")
  // 没声明 storage.write 的插件：写存储被拒，读自己的存储不受影响
  let reader = host_manifest([]) catch { _ => fail("构造失败") }
  let write = @plugin-system.handle_host_request(
    reader,
    services,
    "host/storage.set",
    Json::object({ "key": Json::string("k"), "value": Json::number(1) }),
  )
  assert_true(reply_error(write).contains("permission_denied"))
  let read = @plugin-system.handle_host_request(
    reader,
    services,
    "host/storage.get",
    Json::object({ "key": Json::string("k") }),
  )
  assert_eq(reply_result(read).stringify(), "{\"found\":false,\"value\":null}")
  db.close()
}

///|
async test "host：存储读写往返、跨插件隔离、非法 key 拒绝" {
  let (services, _sink, db) = host_services("storage")
  let a = host_manifest(["storage.write"], id="a.plugin") catch {
    _ => fail("构造失败")
  }
  let b = host_manifest(["storage.write"], id="a.other") catch {
    _ => fail("构造失败")
  }
  let set = @plugin-system.handle_host_request(
    a,
    services,
    "host/storage.set",
    Json::object({
      "key": Json::string("world/tick"),
      "value": Json::object({ "n": Json::number(42) }),
    }),
  )
  assert_eq(reply_result(set).stringify(), "{\"ok\":true}")
  let get = @plugin-system.handle_host_request(
    a,
    services,
    "host/storage.get",
    Json::object({ "key": Json::string("world/tick") }),
  )
  assert_eq(
    reply_result(get).stringify(),
    "{\"found\":true,\"value\":{\"n\":42}}",
  )
  // 另一个插件读同名 key：找不到（命名空间隔离）
  let other = @plugin-system.handle_host_request(
    b,
    services,
    "host/storage.get",
    Json::object({ "key": Json::string("world/tick") }),
  )
  assert_eq(reply_result(other).stringify(), "{\"found\":false,\"value\":null}")
  // 非法 key / 缺 value
  let bad_key = @plugin-system.handle_host_request(
    a,
    services,
    "host/storage.set",
    Json::object({
      "key": Json::string("../escape"),
      "value": Json::number(1),
    }),
  )
  assert_true(reply_error(bad_key).contains("key 非法"))
  let no_value = @plugin-system.handle_host_request(
    a,
    services,
    "host/storage.set",
    Json::object({ "key": Json::string("k") }),
  )
  assert_true(reply_error(no_value).contains("缺少 value"))
  db.close()
}

///|
async test "host：日志写进核心日志，带 plugin_id 前缀" {
  let (services, sink, db) = host_services("log")
  let manifest = host_manifest([]) catch { _ => fail("构造失败") }
  let reply = @plugin-system.handle_host_request(
    manifest,
    services,
    "host/log",
    Json::object({
      "level": Json::string("warn"),
      "message": Json::string("世界 tick 失败"),
    }),
  )
  assert_eq(reply_result(reply).stringify(), "{\"ok\":true}")
  let lines = sink.lines()
  assert_eq(lines.length(), 1)
  assert_true(lines[0].contains("[a.b] 世界 tick 失败"))
  assert_true(lines[0].contains("\"plugin_id\":\"a.b\""))
  assert_true(lines[0].contains("\"level\":\"WARN\""))
  // 级别拼错直接报错，不静默降级
  let bad = @plugin-system.handle_host_request(
    manifest,
    services,
    "host/log",
    Json::object({
      "level": Json::string("loud"),
      "message": Json::string("x"),
    }),
  )
  assert_true(reply_error(bad).contains("未知级别"))
  db.close()
}

///|
async test "host：message.send 只把契约字段交给核心，结果原样回传" {
  let path = "/tmp/yanxin-tools-host-msg-\{@env.now()}.db"
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@plugin-system.plugin_storage_migration()]) catch {
    _ => fail("迁移失败")
  }
  let seen : Array[Json] = []
  let services = @plugin-system.HostServices::new(
    db,
    @log.Logger::new("test", sink=@log.LogSink::Memory(@log.MemorySink::new())),
    "agent1",
    async fn(request) {
      seen.push(request)
      Json::object({
        "ok": Json::boolean(false),
        "denied": Json::string("免打扰时段"),
      })
    },
  )
  let manifest = host_manifest(["message.send"]) catch { _ => fail("构造失败") }
  let reply = @plugin-system.handle_host_request(
    manifest,
    services,
    "host/message.send",
    Json::object({
      "channel": Json::string("qq"),
      "target": Json::string("g1"),
      "content": Json::string("该起床了"),
      "reason": Json::string("world.tick"),
      "urgency": Json::string("low"),
      "token": Json::string("插件塞的私货"),
    }),
  )
  let result = reply_result(reply)
  assert_eq(
    result.stringify(),
    "{\"ok\":false,\"denied\":\"免打扰时段\"}",
  )
  assert_eq(seen.length(), 1)
  assert_false(seen[0].stringify().contains("token"))
  assert_true(seen[0].stringify().contains("world.tick"))
  // 缺字段：直接报错，不进核心通道
  let missing = @plugin-system.handle_host_request(
    manifest,
    services,
    "host/message.send",
    Json::object({ "channel": Json::string("qq") }),
  )
  assert_true(reply_error(missing).contains("target 不能为空"))
  assert_eq(seen.length(), 1)
  db.close()
}

///|
async test "host：memory 委派给后端，没接后端就报错" {
  let (services, _sink, db) = host_services("memory")
  let manifest = host_manifest(["memory.read", "memory.write"]) catch {
    _ => fail("构造失败")
  }
  let no_backend = @plugin-system.handle_host_request(
    manifest,
    services,
    "host/memory.recall",
    Json::object({ "query": Json::string("猫") }),
  )
  assert_true(reply_error(no_backend).contains("未接入记忆"))
  let calls : Array[String] = []
  let with_backend = @plugin-system.HostServices::new(
    db,
    @log.Logger::new("test", sink=@log.LogSink::Memory(@log.MemorySink::new())),
    "agent1",
    async fn(_request) { Json::null() },
    memory=Some(async fn(op, params) {
      calls.push(op + ":" + params.stringify())
      @plugin-system.HostReply::Result(
        Json::object({ "items": Json::array([]) }),
      )
    }),
  )
  let recall = @plugin-system.handle_host_request(
    manifest,
    with_backend,
    "host/memory.recall",
    Json::object({ "query": Json::string("猫") }),
  )
  assert_eq(reply_result(recall).stringify(), "{\"items\":[]}")
  let write = @plugin-system.handle_host_request(
    manifest,
    with_backend,
    "host/memory.write",
    Json::object({ "content": Json::string("用户喜欢猫") }),
  )
  assert_eq(reply_result(write).stringify(), "{\"items\":[]}")
  assert_eq(calls.length(), 2)
  assert_true(calls[0].has_prefix("recall:"))
  assert_true(calls[1].has_prefix("write:"))
  db.close()
}
