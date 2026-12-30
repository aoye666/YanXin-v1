///|
/// 测试里的假插件：bind 一个 UDS，按脚本回核心的请求。
///
/// 收到 `plugin/init` 时先发一条 host 请求（id 在插件段，从 1000001 起），
/// 等核心的响应记进 `host_replies`，再回 init。`mode`：
/// - `"ok"`：正常回包；
/// - `"silent"`：host 请求照发，但 init 不回包（核心那边应该超时）；
/// - `"hangup"`：收到 init 直接断开（核心那边应该立刻失败）。
async fn fake_plugin(
  server : @ipc.UdsServer,
  host_method : String,
  host_params : Json,
  host_replies : Array[Json],
  mode : String,
) -> Unit {
  let conn = server.accept() catch { _ => return }
  for ;; {
    let line = conn.read_until("\n") catch { _ => break }
    let text = match line {
      Some(value) => value.trim().to_owned()
      None => break
    }
    if text == "" {
      continue
    }
    match @ipc.decode(text) {
      Some(@ipc.Message::Request(id~, method_name~, ..)) =>
        match method_name {
          "plugin/init" => {
            if mode == "hangup" {
              break
            }
            // 插件段的 Response（自己请求的回包形状）：核心必须忽略，不能当成
            // 核心请求的响应。
            conn.write(
              @utf8.encode(
                @ipc.encode_response(
                  1_000_002,
                  Json::object({ "stray": Json::boolean(true) }),
                ) +
                "\n",
              ),
            ) catch {
              _ => break
            }
            conn.write(
              @utf8.encode(
                @ipc.encode_request(1_000_001, host_method, host_params) + "\n",
              ),
            ) catch {
              _ => break
            }
            // 等核心对 host 请求的响应
            for ;; {
              let reply_line = conn.read_until("\n") catch { _ => break }
              match reply_line {
                Some(value) =>
                  match @ipc.decode(value.trim()) {
                    Some(
                      @ipc.Message::Response(id=response_id, result~, error~),
                    ) =>
                      if response_id == 1_000_001 {
                        host_replies.push(
                          if error != "" {
                            Json::object({ "error": Json::string(error) })
                          } else {
                            result
                          },
                        )
                        break
                      }
                    _ => ()
                  }
                None => break
              }
            }
            if mode == "silent" {
              continue
            }
            conn.write(
              @utf8.encode(
                @ipc.encode_response(
                  id,
                  Json::object({
                    "ok": Json::boolean(true),
                    "tools": Json::array([
                      Json::object({
                        "name": Json::string("echo"),
                        "description": Json::string("回显"),
                        "risk": Json::string("read"),
                        "parameters": Json::string("{\"type\":\"object\"}"),
                      }),
                    ]),
                  }),
                ) +
                "\n",
              ),
            ) catch {
              _ => break
            }
          }
          "plugin/health" =>
            conn.write(
              @utf8.encode(
                @ipc.encode_response(
                  id,
                  Json::object({ "status": Json::string("healthy") }),
                ) +
                "\n",
              ),
            ) catch {
              _ => break
            }
          _ =>
            conn.write(
              @utf8.encode(
                @ipc.encode_response(id, Json::null(), error="未知方法") + "\n",
              ),
            ) catch {
              _ => break
            }
        }
      _ => ()
    }
  }
  conn.close()
  server.close()
}

///|
async fn connection_fixture(
  tag : String,
  permissions : Array[String],
  host_method : String,
  host_params : Json,
  mode : String,
  group : @async.TaskGroup[Unit],
  host_replies : Array[Json],
) -> (@plugin-system.PluginConnection, @storage.Db, String) {
  let dir = "/tmp/yanxin-tools-conn-\{tag}-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("建临时目录失败")
  }
  let socket = dir + "/p.sock"
  let db_path = dir + "/plugins.db"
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
  let manifest = host_manifest(permissions) catch { _ => fail("构造失败") }
  let server = @ipc.UdsServer::bind(socket) catch { _ => fail("bind 失败") }
  group.spawn_bg(async fn() {
    fake_plugin(server, host_method, host_params, host_replies, mode)
  })
  let conn = @plugin-system.PluginConnection::connect(
    group, socket, manifest, Some(services),
  ) catch {
    _ => fail("连接失败")
  }
  (conn, db, dir)
}

///|
async test "connection：核心请求与插件 host 请求在同一条连接上并发，id 互不串" {
  let replies : Array[Json] = []
  @async.with_task_group(group => {
    let (conn, db, dir) = connection_fixture(
      "ok",
      ["storage.write"],
      "host/storage.set",
      Json::object({
        "key": Json::string("tick"),
        "value": Json::number(7),
      }),
      "ok",
      group,
      replies,
    )
    let init = conn.request("plugin/init", Json::null()) catch {
      _ => fail("init 失败")
    }
    let tools = @plugin-system.parse_plugin_tools(init)
    assert_eq(tools.length(), 1)
    assert_eq(tools[0].name(), "echo")
    assert_eq(tools[0].risk(), "read")
    assert_eq(tools[0].parameters(), "{\"type\":\"object\"}")
    let health = conn.request("plugin/health", Json::null()) catch {
      _ => fail("health 失败")
    }
    assert_true(health.stringify().contains("healthy"))
    // 插件自己 id 段的请求：核心不认识，报错而不是当成功
    let unknown = try {
      let _ = conn.request("plugin/nope", Json::null()) catch { e => raise e }
      "accepted"
    } catch {
      _ => "rejected"
    }
    assert_eq(unknown, "rejected")
    conn.close()
    db.close()
    @fs.rmdir(dir, recursive=true) catch { _ => () }
  })
  assert_eq(replies.length(), 1)
  assert_eq(replies[0].stringify(), "{\"ok\":true}")
}

///|
async test "connection：插件的 host 请求过权限门，没声明就回 permission_denied" {
  let replies : Array[Json] = []
  @async.with_task_group(group => {
    let (conn, db, dir) = connection_fixture(
      "denied",
      [],
      "host/message.send",
      Json::object({
        "channel": Json::string("qq"),
        "target": Json::string("g1"),
        "content": Json::string("hi"),
      }),
      "ok",
      group,
      replies,
    )
    // 插件的 host 请求被拒，不影响核心自己的 init
    let init = conn.request("plugin/init", Json::null()) catch {
      _ => fail("init 失败")
    }
    assert_true(init.stringify().contains("\"ok\":true"))
    conn.close()
    db.close()
    @fs.rmdir(dir, recursive=true) catch { _ => () }
  })
  assert_eq(replies.length(), 1)
  match replies[0] {
    Object(map) =>
      match map.get("error") {
        Some(String(message)) => assert_true(message.contains("permission_denied"))
        _ => fail("预期 error 字段：\{replies[0].stringify()}")
      }
    _ => fail("预期对象：\{replies[0].stringify()}")
  }
}

///|
async test "connection：插件不回包时核心请求超时，host 请求照常处理" {
  let replies : Array[Json] = []
  @async.with_task_group(group => {
    let (conn, db, dir) = connection_fixture(
      "silent",
      ["storage.write"],
      "host/storage.set",
      Json::object({ "key": Json::string("k"), "value": Json::number(1) }),
      "silent",
      group,
      replies,
    )
    let outcome = try {
      let _ = conn.request("plugin/init", Json::null(), timeout_ms=300) catch {
        e => raise e
      }
      "accepted"
    } catch {
      @plugin-system.PluginProcessError::PluginProcessError(message~) => message
      _ => "other"
    }
    assert_true(outcome.contains("超时"))
    // 超时之后连接还能用
    let health = conn.request("plugin/health", Json::null()) catch {
      _ => fail("health 失败")
    }
    assert_true(health.stringify().contains("healthy"))
    conn.close()
    db.close()
    @fs.rmdir(dir, recursive=true) catch { _ => () }
  })
  assert_eq(replies.length(), 1)
  assert_eq(replies[0].stringify(), "{\"ok\":true}")
}

///|
async test "connection：插件断开时等待中的请求立刻失败" {
  let replies : Array[Json] = []
  @async.with_task_group(group => {
    let (conn, db, dir) = connection_fixture(
      "hangup",
      [],
      "host/log",
      Json::object({ "message": Json::string("x") }),
      "hangup",
      group,
      replies,
    )
    let outcome = try {
      let _ = conn.request("plugin/init", Json::null(), timeout_ms=5000) catch {
        e => raise e
      }
      "accepted"
    } catch {
      @plugin-system.PluginProcessError::PluginProcessError(message~) => message
      _ => "other"
    }
    assert_true(outcome.contains("连接已关闭"))
    assert_true(conn.is_closed())
    // 关闭后再发：直接失败
    let after = try {
      let _ = conn.request("plugin/health", Json::null()) catch { e => raise e }
      "accepted"
    } catch {
      _ => "rejected"
    }
    assert_eq(after, "rejected")
    db.close()
    @fs.rmdir(dir, recursive=true) catch { _ => () }
  })
}
