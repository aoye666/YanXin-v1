///|
/// Slash 命令基础设施测试（阶段 1）。
///
/// 重点：解析、三身份权限、字段级偏好、日志脱敏，以及 QQ dispatch 入口
/// 「命令不进 LLM、不写 messages、不产生 llm_usage」的端到端断言。
async fn command_app(tag : String) -> (@web-console.ConsoleApp, String) {
  let db = @storage.Db::open("/tmp/yanxin-cmd-\{tag}-\{@env.now()}.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
    @channel-gateway.channel_migration(),
    @llm-gateway.usage_migration(),
  ]) catch {
    @storage.SqliteError::SqliteError(message~) => fail("迁移失败：\{message}")
  }
  let dir = @fs.tmpdir(prefix="yanxin-cmd-dir-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  (@web-console.ConsoleApp::new(db, data_dir=dir), dir)
}

///|
fn make_ctx(
  app : @web-console.ConsoleApp,
  peer~ : String = "OWNER-1",
  is_owner~ : Bool = true,
) -> @web-console.CommandContext {
  @web-console.CommandContext::new(
    app,
    "acc-q",
    "qq-official",
    peer,
    "yanzhi",
    is_owner~,
    allow_tools=is_owner,
  )
}

///|
fn row_count(db : @storage.Db, table : String) -> Int64 {
  let result = db.query_int("SELECT COUNT(*) FROM " + table) catch { _ => None }
  match result {
    Some(value) => value
    None => -1L
  }
}

///|
test "命令解析：大小写、空白、参数与非命令" {
  let s = @web-console.parse_slash_command("  /STATUS  ")
  assert_eq(s.map(fn(v) { v.name }), Some("status"))
  assert_eq(s.map(fn(v) { v.args.length() }), Some(0))
  let m = @web-console.parse_slash_command("/Model\tSET  hy4.1-flash  ")
  assert_eq(m.map(fn(v) { v.name }), Some("model"))
  assert_eq(m.map(fn(v) { v.args }), Some(["SET", "hy4.1-flash"]))
  assert_true(@web-console.parse_slash_command("hello /status").is_none())
  assert_true(@web-console.parse_slash_command("   ").is_none())
  assert_true(@web-console.is_slash_command("  /status"))
  assert_false(@web-console.is_slash_command("[群成员 A] /status"))
  assert_eq(
    @web-console.parse_slash_command("/").map(fn(v) { v.name }),
    Some(""),
  )
}

///|
async test "命令权限：主人私聊 / 陌生人私聊 / 群聊三身份" {
  let (app, dir) = command_app("perm")
  let owner = make_ctx(app)
  let guest = make_ctx(app, peer="guest:OWNER-2", is_owner=false)
  let group = make_ctx(app, peer="group:G1", is_owner=false)
  assert_false(@web-console.command_permission_denied(owner))
  assert_true(@web-console.command_permission_denied(guest))
  assert_true(@web-console.command_permission_denied(group))
  for raw in ["/help", "/status", "/reset", "/compact"] {
    assert_eq(
      @web-console.execute_slash_command(guest, raw),
      "该命令仅在主人私聊可用",
    )
    assert_eq(
      @web-console.execute_slash_command(group, raw),
      "该命令仅在主人私聊可用",
    )
  }
  assert_true(
    @web-console.execute_slash_command(owner, "/help").contains("/status"),
  )
  assert_eq(row_count(app.db, "messages"), 0L)
  assert_eq(row_count(app.db, "llm_usage"), 0L)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "状态键与字段级偏好清理：按 account/channel/peer 隔离" {
  let (app, dir) = gateway_app("pref")
  let ctx = make_ctx(app)
  assert_eq(
    ctx.pref_key("session_id"),
    "chat.acc-q.qq-official.OWNER-1.session_id",
  )
  let session = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  ctx.write_pref("session_id", session.id())
  ctx.write_pref("model", "p1/m2")
  ctx.write_pref("temperature", "0.3")
  ctx.write_pref("approval", "deny")
  let status = @web-console.execute_slash_command(ctx, "/status")
  assert_true(status.contains(session.id()))
  assert_true(status.contains("p1/m2"))
  assert_true(status.contains("0.3"))
  assert_true(status.contains("deny"))
  ctx.clear_pref_fields(["model", "temperature", "approval"])
  assert_eq(ctx.read_pref("session_id"), Some(session.id()))
  assert_eq(ctx.read_pref("model"), None)
  assert_eq(ctx.read_pref("temperature"), None)
  assert_eq(ctx.read_pref("approval"), None)
  // 另一个 peer 看不到这份偏好
  let other = make_ctx(app, peer="OWNER-2")
  assert_eq(other.read_pref("session_id"), None)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "命令日志脱敏：只记命令名 / 身份 / 结果，不记参数与原文" {
  let (app, dir) = gateway_app("redact")
  let ctx = make_ctx(app)
  let reply = @web-console.execute_slash_command(
    ctx, "/model set p1/SECRET-MODEL-TOKEN",
  )
  assert_true(reply.contains("模型不存在"))
  let day = @env.now() / 86400000UL
  let log = @fs.read_file(dir + "/logs/console." + day.to_string() + ".log").text() catch {
    _ => fail("读命令日志失败")
  }
  assert_true(log.contains("\"module\":\"command\""))
  assert_true(log.contains("命令=model"))
  assert_true(log.contains("身份=owner"))
  assert_false(log.contains("SECRET-MODEL-TOKEN"))
  assert_false(log.contains("/model set"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 假 QQ 被动回复 API：记录收到的请求，回 200。
async fn fake_qq_api(
  port : @socket.TcpServer,
  requests : Array[String],
  stop_after : Int32,
) -> Unit {
  for _i = 0; _i < stop_after; _i = _i + 1 {
    let (conn, _addr) = port.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let request = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let body = sc.read_all() catch { _ => @utf8.encode("") }
    requests.push(request.path + " " + (body.text() catch { _ => "" }))
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(200, "OK", extra_headers=headers) catch {
      _ => ()
    }
    sc.write(@utf8.encode("{\"id\":\"reply-1\"}")) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
  }
}

///|
/// 假 QQ API：第一笔被动回复回 401（token 过期）；`/token` 端点回新 token；
/// 带新 token 的重试回 200。记录每个请求的 `path | Authorization`。
async fn fake_qq_api_401(
  port : @socket.TcpServer,
  requests : Array[String],
  stop_after : Int32,
) -> Unit {
  for _i = 0; _i < stop_after; _i = _i + 1 {
    let (conn, _addr) = port.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let parsed = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let _body = sc.read_all() catch { _ => @utf8.encode("") }
    let auth = match
      parsed.headers.get(@http.CaseInsensitiveString("authorization")) {
      Some(value) => value
      None => ""
    }
    let path = parsed.path
    requests.push(path + " | " + auth)
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    let ok_body = if path == "/token" {
      "{\"access_token\":\"fresh-token\"}"
    } else if auth == "QQBot fresh-token" {
      "{\"id\":\"reply-1\"}"
    } else {
      ""
    }
    if ok_body == "" {
      sc.send_response(401, "Unauthorized", extra_headers=headers) catch {
        _ => ()
      }
      sc.write(@utf8.encode(
        "{\"message\":\"AccessToken无效或过期\",\"code\":11244}",
      )) catch {
        _ => ()
      }
    } else {
      sc.send_response(200, "OK", extra_headers=headers) catch { _ => () }
      sc.write(@utf8.encode(ok_body)) catch { _ => () }
    }
    sc.end_response() catch { _ => () }
    sc.close()
  }
}

///|
/// QQ 入口集成：主人私聊与群聊都命中命令拦截，只走 qq_send_passive，
/// 不进 Agent、不写 messages、不产生 llm_usage。
/// 两个场景合并成一个测试，避免并行测试争抢 YANXIN_QQ_API_BASE。
async test "QQ 入口：/status 命中命令拦截，不进 LLM 与历史" {
  let (app, dir) = command_app("qq-entry")
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let base = "http://127.0.0.1:" + listen.to_string()
  @env.set_env_var("YANXIN_QQ_API_BASE", base)
  let requests : Array[String] = []
  let account = @channel-gateway.ChannelAccount::new(
    "acc-q",
    "qq-official",
    "yanzhi",
    endpoint="production",
  )
  let credentials = @web-console.QqCredentials::new(
    "app", "secret", "production",
  )
  let private_payload =
    #|{"t":"C2C_MESSAGE_CREATE","d":{"id":"msg-1","content":"/status","author":{"user_openid":"OWNER-1"}}}
  let group_payload =
    #|{"t":"GROUP_AT_MESSAGE_CREATE","d":{"id":"msg-2","group_openid":"G1","content":"/status","author":{"user_openid":"U1"}}}
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_qq_api(port, requests, 2))
    @async.sleep(80)
    // 建立主人身份（TOFU）
    assert_true(@web-console.qq_is_owner(app, "acc-q", "OWNER-1"))
    let tokens = @web-console.QqTokenBox::new("token")
    @web-console.qq_handle_dispatch(
      app, account, credentials, tokens, private_payload,
    )
    @web-console.qq_handle_dispatch(
      app, account, credentials, tokens, group_payload,
    )
    assert_eq(requests.length(), 2)
    assert_true(requests[0].contains("/v2/users/OWNER-1/messages"))
    assert_true(requests[0].contains("状态"))
    assert_true(requests[1].contains("/v2/groups/G1/messages"))
    assert_true(requests[1].contains("该命令仅在主人私聊可用"))
  })
  // ---- 回复 401（token 过期）：刷新 token 并重试一次 ----
  let port2 = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen2 = port2.addr.port()
  let base2 = "http://127.0.0.1:" + listen2.to_string()
  @env.set_env_var("YANXIN_QQ_API_BASE", base2)
  @env.set_env_var("YANXIN_QQ_TOKEN_URL", base2 + "/token")
  let requests2 : Array[String] = []
  let tokens2 = @web-console.QqTokenBox::new("old-token")
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_qq_api_401(port2, requests2, 3))
    @async.sleep(80)
    @web-console.qq_handle_dispatch(
      app, account, credentials, tokens2, private_payload,
    )
    assert_eq(requests2.length(), 3)
    assert_true(requests2[0].contains("/v2/users/OWNER-1/messages"))
    assert_true(requests2[0].contains("| QQBot old-token"))
    assert_true(requests2[1].contains("/token"))
    assert_true(requests2[2].contains("| QQBot fresh-token"))
    assert_eq(tokens2.value, "fresh-token")
  })
  @env.unset_env_var("YANXIN_QQ_TOKEN_URL")
  @env.unset_env_var("YANXIN_QQ_API_BASE")
  assert_eq(row_count(app.db, "messages"), 0L)
  assert_eq(row_count(app.db, "llm_usage"), 0L)
  assert_eq(row_count(app.db, "sessions"), 0L)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
fn insert_msg(
  db : @storage.Db,
  session_id : String,
  seq : Int32,
  role : String,
  content : String,
) -> Unit {
  db.exec(
    "INSERT INTO messages (session_id, seq, role, content, tokens, created_at) VALUES ('" +
    session_id +
    "', " +
    seq.to_string() +
    ", '" +
    role +
    "', '" +
    content +
    "', 0, " +
    @env.now().to_string() +
    ")",
  ) catch {
    _ => ()
  }
}

///|
fn msg_count(db : @storage.Db, session_id : String) -> Int64 {
  let result = db.query_int(
    "SELECT COUNT(*) FROM messages WHERE session_id = '" + session_id + "'",
  ) catch {
    _ => None
  }
  match result {
    Some(value) => value
    None => -1L
  }
}

///|
async test "会话 /new：新建独立会话，只改 session_id，保留其他偏好" {
  let (app, dir) = command_app("new")
  let ctx = make_ctx(app)
  let first = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  ctx.write_pref("model", "hy4.1-flash")
  ctx.write_pref("approval", "deny")
  assert_eq(@web-console.effective_session_id(ctx), first.id())
  let reply = @web-console.execute_slash_command(ctx, "/new")
  assert_true(reply.contains("已开启新会话"))
  let second = @web-console.effective_session_id(ctx)
  assert_true(second != first.id())
  assert_eq(ctx.read_pref("model"), Some("hy4.1-flash"))
  assert_eq(ctx.read_pref("approval"), Some("deny"))
  // 归属校验：新会话属于当前 (agent, channel, peer, mode)
  let owned = @agent-engine.Session::find_owned(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
    second,
  ) catch {
    _ => None
  }
  assert_true(owned.is_some())
  let foreign = @agent-engine.Session::find_owned(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-2",
    "companion",
    second,
  ) catch {
    _ => None
  }
  assert_true(foreign.is_none())
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "会话 /clear 与 /reset：字段级偏好矩阵" {
  let (app, dir) = command_app("clear-reset")
  let ctx = make_ctx(app)
  let session = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  insert_msg(app.db, session.id(), 1, "user", "你好")
  insert_msg(app.db, session.id(), 2, "assistant", "在")
  ctx.write_pref("session_id", session.id())
  ctx.write_pref("model", "hy4.1-flash")
  ctx.write_pref("temperature", "0.2")
  ctx.write_pref("approval", "plan")
  let cleared = @web-console.execute_slash_command(ctx, "/clear")
  assert_true(cleared.contains("已清空"))
  assert_eq(msg_count(app.db, session.id()), 0L)
  assert_eq(ctx.read_pref("session_id"), Some(session.id()))
  assert_eq(ctx.read_pref("model"), Some("hy4.1-flash"))
  assert_eq(ctx.read_pref("temperature"), Some("0.2"))
  assert_eq(ctx.read_pref("approval"), Some("plan"))
  insert_msg(app.db, session.id(), 3, "user", "再来")
  let reset = @web-console.execute_slash_command(ctx, "/reset")
  assert_true(reset.contains("已清空"))
  assert_eq(msg_count(app.db, session.id()), 0L)
  assert_eq(ctx.read_pref("session_id"), Some(session.id()))
  assert_eq(ctx.read_pref("model"), None)
  assert_eq(ctx.read_pref("temperature"), None)
  assert_eq(ctx.read_pref("approval"), None)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "会话 /undo：按 user 边界删到末尾，含 assistant/tool 与失败请求" {
  let (app, dir) = command_app("undo")
  let ctx = make_ctx(app)
  let session = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  insert_msg(app.db, session.id(), 1, "user", "第一轮")
  insert_msg(app.db, session.id(), 2, "assistant", "回复一")
  insert_msg(app.db, session.id(), 3, "user", "第二轮")
  insert_msg(app.db, session.id(), 4, "assistant", "工具调用")
  insert_msg(app.db, session.id(), 5, "tool", "工具结果")
  assert_eq(msg_count(app.db, session.id()), 5L)
  let reply = @web-console.execute_slash_command(ctx, "/undo")
  assert_true(reply.contains("已撤回上一轮"))
  assert_eq(msg_count(app.db, session.id()), 2L)
  let rows = app.db.query_rows(
    "SELECT content FROM messages WHERE session_id = '" +
    session.id() +
    "' ORDER BY seq",
  ) catch {
    _ => []
  }
  let contents : Array[String] = []
  for row in rows {
    contents.push(row.get_text(0))
  }
  assert_eq(contents, ["第一轮", "回复一"])
  // 失败请求（只有 user 没有 assistant）也能撤回
  insert_msg(app.db, session.id(), 6, "user", "失败请求")
  let again = @web-console.execute_slash_command(ctx, "/undo")
  assert_true(again.contains("已撤回上一轮"))
  assert_eq(msg_count(app.db, session.id()), 2L)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "会话 /sessions 与 /resume：归属校验，切换后生效且保留偏好" {
  let (app, dir) = command_app("resume")
  let ctx = make_ctx(app)
  let first = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  let second = @agent-engine.Session::create_new(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("创建会话失败")
  }
  let foreign = @agent-engine.Session::create_new(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-2",
    "companion",
  ) catch {
    _ => fail("创建会话失败")
  }
  ctx.write_pref("session_id", first.id())
  ctx.write_pref("model", "hy4.1-flash")
  let list = @web-console.execute_slash_command(ctx, "/sessions")
  assert_true(list.contains(first.id() + "（当前）"))
  assert_true(list.contains(second.id()))
  assert_false(list.contains(foreign.id()))
  let denied = @web-console.execute_slash_command(
    ctx,
    "/resume " + foreign.id(),
  )
  assert_eq(denied, "会话不存在或不属于当前对话")
  assert_eq(@web-console.effective_session_id(ctx), first.id())
  let switched = @web-console.execute_slash_command(
    ctx,
    "/resume " + second.id(),
  )
  assert_true(switched.contains("已切换会话"))
  assert_eq(@web-console.effective_session_id(ctx), second.id())
  assert_eq(ctx.read_pref("model"), Some("hy4.1-flash"))
  // 伪造越权 session_id 时不生效，回退按四字段查
  ctx.write_pref("session_id", foreign.id())
  assert_eq(@web-console.effective_session_id(ctx), first.id())
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 带网关配置的测试 app：两个上游、三个模型。
async fn gateway_app(tag : String) -> (@web-console.ConsoleApp, String) {
  let (app, dir) = command_app(tag)
  let config =
    #|{"llm":{"providers":[{"name":"p1","base_url":"http://127.0.0.1:1/v1","key_ref":"k1","models":["m1","m2"]},{"name":"p2","base_url":"http://127.0.0.1:1/v1","key_ref":"k2","models":["m3"]}],"models":{"default":[{"provider":"p1","model":"m1"}]}}}
  @fs.write_file(dir + "/config.yml", @utf8.encode(config)) catch {
    _ => fail("写网关配置失败")
  }
  (app, dir)
}

///|
async test "模型 /models 与 /model：列出、切换、校验、回退默认" {
  let (app, dir) = gateway_app("model")
  let ctx = make_ctx(app)
  let parsed = @llm-gateway.parse_gateway_config(
    @json.parse(@fs.read_file(dir + "/config.yml").text() catch { _ => "{}" }) catch {
      _ => fail("解析配置失败")
    },
  ) catch {
    _ => fail("解析网关配置失败")
  }
  assert_eq(@web-console.available_models(parsed), ["p1/m1", "p1/m2", "p2/m3"])
  assert_eq(@web-console.effective_model(ctx, parsed), ("p1", "m1"))
  let list = @web-console.execute_slash_command(ctx, "/models")
  assert_true(list.contains("p1/m1（当前）"))
  assert_true(list.contains("p2/m3"))
  assert_eq(@web-console.execute_slash_command(ctx, "/model list"), list)
  assert_true(
    @web-console.execute_slash_command(ctx, "/model").contains("p1/m1"),
  )
  assert_true(
    @web-console.execute_slash_command(ctx, "/model set p2/m3").contains(
      "已切换模型",
    ),
  )
  assert_eq(ctx.read_pref("model"), Some("p2/m3"))
  assert_eq(@web-console.effective_model(ctx, parsed), ("p2", "m3"))
  assert_true(
    @web-console.execute_slash_command(ctx, "/model set p2/nope").contains(
      "模型不存在",
    ),
  )
  assert_true(
    @web-console.execute_slash_command(ctx, "/model set nope/m1").contains(
      "上游不存在",
    ),
  )
  assert_true(
    @web-console.execute_slash_command(ctx, "/model set badid").contains(
      "用法",
    ),
  )
  // 损坏的偏好不生效，回退默认
  ctx.write_pref("model", "p2/gone")
  assert_eq(@web-console.effective_model(ctx, parsed), ("p1", "m1"))
  let status = @web-console.execute_slash_command(ctx, "/status")
  assert_true(status.contains("p1/m1"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
test "pick_default_model：优先 default 别名候选，失效时回退第一项" {
  let alias = @llm-gateway.parse_gateway_config(
    @json.parse(
      (
        #|{
        #|  "llm": {
        #|    "providers": [
        #|      {"name": "p1", "base_url": "http://127.0.0.1:1/v1", "key_ref": "k1", "models": ["m1"]},
        #|      {"name": "p2", "base_url": "http://127.0.0.1:1/v1", "key_ref": "k2", "models": ["m3"]}
        #|    ],
        #|    "models": {
        #|      "default": [{"provider": "p2", "model": "m3"}]
        #|    }
        #|  }
        #|}
      ),
    ) catch {
      _ => fail("解析 JSON 失败")
    },
  ) catch {
    _ => fail("解析网关配置失败")
  }
  assert_eq(@web-console.pick_default_model(alias), ("p2", "m3"))
  let dead = @llm-gateway.parse_gateway_config(
    @json.parse(
      (
        #|{
        #|  "llm": {
        #|    "providers": [
        #|      {"name": "p1", "base_url": "http://127.0.0.1:1/v1", "key_ref": "k1", "models": ["m1"]}
        #|    ],
        #|    "models": {
        #|      "default": [{"provider": "p1", "model": "gone"}]
        #|    }
        #|  }
        #|}
      ),
    ) catch {
      _ => fail("解析 JSON 失败")
    },
  ) catch {
    _ => fail("解析网关配置失败")
  }
  assert_eq(@web-console.pick_default_model(dead), ("p1", "m1"))
}

///|
async test "温度 /temperature：数值边界、NaN/Inf、reset 与请求透传" {
  let (app, dir) = gateway_app("temp")
  let ctx = make_ctx(app)
  assert_true(
    @web-console.execute_slash_command(ctx, "/temperature").contains(
      "跟随模型默认",
    ),
  )
  assert_eq(@web-console.effective_temperature(ctx), None)
  assert_eq(
    @web-console.execute_slash_command(ctx, "/temperature 0"),
    "已设置温度：0（对下一轮对话生效）",
  )
  assert_eq(@web-console.effective_temperature(ctx), Some(0.0))
  assert_true(
    @web-console.execute_slash_command(ctx, "/temperature 2").contains(
      "已设置温度",
    ),
  )
  assert_eq(@web-console.effective_temperature(ctx), Some(2.0))
  for invalid in ["-0.1", "2.1", "NaN", "inf", "abc", "1e999"] {
    let reply = @web-console.execute_slash_command(
      ctx,
      "/temperature " + invalid,
    )
    assert_true(reply.contains("0 到 2 之间"))
  }
  assert_true(
    @web-console.execute_slash_command(ctx, "/temperature 0.3").contains(
      "已设置温度",
    ),
  )
  assert_eq(@web-console.effective_temperature(ctx), Some(0.3))
  assert_true(
    @web-console.execute_slash_command(ctx, "/temperature").contains("0.3"),
  )
  assert_eq(
    @web-console.execute_slash_command(ctx, "/temperature reset"),
    "已重置温度：跟随模型默认",
  )
  assert_eq(@web-console.effective_temperature(ctx), None)
  // 透传到请求体：None 不出现 temperature 字段，Some 出现在四种协议里
  let plain = @llm-gateway.ChatRequest::new("default")
  assert_false(
    @llm-gateway.build_chat_body(plain, "m1")
    .stringify()
    .contains("temperature"),
  )
  let warm = plain.with_temperature(0.3)
  assert_true(
    @llm-gateway.build_chat_body(warm, "m1").stringify().contains("temperature"),
  )
  assert_true(
    @llm-gateway.build_anthropic_body(warm, "m1")
    .stringify()
    .contains("temperature"),
  )
  assert_true(
    @llm-gateway.build_gemini_body(warm).stringify().contains("temperature"),
  )
  assert_true(
    @llm-gateway.build_responses_body(warm, "m1")
    .stringify()
    .contains("temperature"),
  )
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "权限 /permissions：四模式校验与生效值" {
  let (app, dir) = command_app("perm-mode")
  let ctx = make_ctx(app)
  for mode in ["normal", "plan", "approval", "deny"] {
    let reply = @web-console.execute_slash_command(
      ctx,
      "/permissions set " + mode,
    )
    assert_true(reply.contains("已切换权限模式"))
    assert_eq(ctx.read_pref("approval"), Some(mode))
    assert_true(
      @web-console.execute_slash_command(ctx, "/permissions").contains(mode),
    )
  }
  assert_true(
    @web-console.execute_slash_command(ctx, "/permissions set root").contains(
      "未知权限模式",
    ),
  )
  assert_eq(ctx.read_pref("approval"), Some("deny"))
  // 审批门按四模式实际执行
  let deny = @agent-engine.ApprovalGate::new(@agent-engine.Deny).decide(
    @agent-engine.Write,
    "write_file",
  )
  assert_true(
    match deny {
      @agent-engine.Decision::Deny(_) => true
      _ => false
    },
  )
  let plan = @agent-engine.ApprovalGate::new(@agent-engine.Plan).decide(
    @agent-engine.Write,
    "write_file",
  )
  assert_true(
    match plan {
      @agent-engine.Decision::NeedsApproval(msg) =>
        msg == "计划待批准：write_file"
      _ => false
    },
  )
  let normal = @agent-engine.ApprovalGate::new(@agent-engine.Normal).decide(
    @agent-engine.Read,
    "read_file",
  )
  assert_true(
    match normal {
      @agent-engine.Decision::Allow => true
      _ => false
    },
  )
  // 损坏偏好回落 normal
  ctx.write_pref("approval", "bogus")
  assert_true(
    match @web-console.effective_approval_mode(ctx) {
      @agent-engine.ApprovalMode::Normal => true
      _ => false
    },
  )
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "用量 /usage：区分普通对话与压缩摘要" {
  let (app, dir) = command_app("usage")
  let ctx = make_ctx(app)
  let now = @env.now().to_string()
  app.db.exec(
    "INSERT INTO llm_usage (at_ms, agent_id, task_id, provider, model, input_tokens, output_tokens, duration_ms, status, error_code) VALUES (" +
    now +
    ", 'yanzhi', '', 'p', 'm', 10, 20, 100, 'ok', '')",
  ) catch {
    _ => ()
  }
  app.db.exec(
    "INSERT INTO llm_usage (at_ms, agent_id, task_id, provider, model, input_tokens, output_tokens, duration_ms, status, error_code) VALUES (" +
    now +
    ", 'yanzhi', 'slash:compact', 'p', 'm', 30, 40, 200, 'ok', '')",
  ) catch {
    _ => ()
  }
  let reply = @web-console.execute_slash_command(ctx, "/usage")
  assert_true(
    reply.contains("普通对话：1 次，输入 10 / 输出 20 tokens"),
  )
  assert_true(
    reply.contains("压缩摘要：1 次，输入 30 / 输出 40 tokens"),
  )
  assert_true(reply.contains("合计：2 次，输入 40 / 输出 60 tokens"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
fn insert_task(
  db : @storage.Db,
  id : String,
  agent_id : String,
  session_id : String?,
  title : String,
  state : String,
) -> Unit {
  let session_sql = match session_id {
    Some(value) => "'" + value + "'"
    None => "NULL"
  }
  db.exec(
    "INSERT INTO tasks (id, agent_id, session_id, title, state, workspace, created_at, updated_at) VALUES ('" +
    id +
    "', '" +
    agent_id +
    "', " +
    session_sql +
    ", '" +
    title +
    "', '" +
    state +
    "', '/tmp', " +
    @env.now().to_string() +
    ", " +
    @env.now().to_string() +
    ")",
  ) catch {
    _ => ()
  }
}

///|
async test "运行管理 /tools：列出内置工具与风险等级" {
  let (app, dir) = command_app("tools")
  let ctx = make_ctx(app)
  let reply = @web-console.execute_slash_command(ctx, "/tools")
  assert_true(reply.contains("可用工具"))
  assert_true(reply.contains("shell [dangerous]"))
  assert_true(reply.contains("read_file [read]"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "运行管理 /skills：空目录与技能目录" {
  let (app, dir) = command_app("skills")
  let ctx = make_ctx(app)
  assert_true(
    @web-console.execute_slash_command(ctx, "/skills").contains("暂无技能"),
  )
  @fs.mkdir(dir + "/skills/alpha", recursive=true, allow_exist=true) catch {
    _ => ()
  }
  @fs.write_file(dir + "/skills/alpha/SKILL.md", @utf8.encode("# alpha")) catch {
    _ => ()
  }
  @fs.write_file(dir + "/skills/beta.md", @utf8.encode("# beta")) catch {
    _ => ()
  }
  let reply = @web-console.execute_slash_command(ctx, "/skills")
  assert_true(reply.contains("alpha"))
  assert_true(reply.contains("beta.md"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "运行管理 /tasks 与 /cancel：列表、归属校验、取消别名" {
  let (app, dir) = command_app("tasks")
  let ctx = make_ctx(app)
  let session = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  let foreign = @agent-engine.Session::create_new(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-2",
    "companion",
  ) catch {
    _ => fail("创建会话失败")
  }
  insert_task(
    app.db,
    "task-a",
    "yanzhi",
    Some(session.id()),
    "写周报",
    "pending",
  )
  insert_task(
    app.db,
    "task-b",
    "yanzhi",
    Some(session.id()),
    "查资料",
    "done",
  )
  insert_task(
    app.db,
    "task-x",
    "yanzhi",
    Some(foreign.id()),
    "别人的任务",
    "pending",
  )
  let list = @web-console.execute_slash_command(ctx, "/tasks")
  assert_true(list.contains("task-a [pending] 写周报"))
  assert_true(list.contains("task-b [done] 查资料"))
  assert_false(list.contains("task-x"))
  assert_eq(list, @web-console.execute_slash_command(ctx, "/tasks list"))
  assert_eq(
    @web-console.execute_slash_command(ctx, "/tasks cancel task-x"),
    "任务不存在或不属于当前对话",
  )
  assert_true(
    @web-console.execute_slash_command(ctx, "/tasks cancel task-a").contains(
      "已取消任务：task-a",
    ),
  )
  assert_true(
    @web-console.execute_slash_command(ctx, "/cancel task-b").contains(
      "已终止",
    ),
  )
  assert_true(
    @web-console.execute_slash_command(ctx, "/cancel").contains(
      "不能中断正在执行的对话",
    ),
  )
  let state = app.db.query_text("SELECT state FROM tasks WHERE id = 'task-a'") catch {
    _ => None
  }
  assert_eq(state, Some("cancelled"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 假 OpenAI 上游：按预设状态码返回摘要内容。
async fn fake_compact_upstream(
  port : @socket.TcpServer,
  status : Int32,
  content : String,
  requests : Array[String],
  stop_after : Int32,
) -> Unit {
  for _i = 0; _i < stop_after; _i = _i + 1 {
    let (conn, _addr) = port.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let request = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let body = sc.read_all() catch { _ => @utf8.encode("") }
    requests.push(request.path + " " + (body.text() catch { _ => "" }))
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(status, "OK", extra_headers=headers) catch {
      _ => ()
    }
    let payload = if status == 200 {
      "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"" +
      content +
      "\"}}],\"usage\":{\"prompt_tokens\":11,\"completion_tokens\":7}}"
    } else {
      "{\"error\":\"upstream down\"}"
    }
    sc.write(@utf8.encode(payload)) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
  }
}

///|
async fn compact_app(
  tag : String,
  port : Int32,
) -> (@web-console.ConsoleApp, String, @agent-engine.Session) {
  let (app, dir) = command_app(tag)
  let config = "{\"llm\":{\"providers\":[{\"name\":\"p1\",\"base_url\":\"http://127.0.0.1:" +
    port.to_string() +
    "/v1\",\"key_ref\":\"k1\",\"models\":[\"m1\"]}],\"governance\":{\"timeout_ms\":5000},\"models\":{\"default\":[{\"provider\":\"p1\",\"model\":\"m1\"}]}}}"
  @fs.write_file(dir + "/config.yml", @utf8.encode(config)) catch {
    _ => fail("写网关配置失败")
  }
  let session = @agent-engine.Session::open(
    app.db,
    "yanzhi",
    "qq-official",
    "OWNER-1",
    "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  (app, dir, session)
}

///|
fn fill_history(db : @storage.Db, session_id : String, count : Int32) -> Unit {
  for i in 0..<count {
    let role = if i % 2 == 0 { "user" } else { "assistant" }
    insert_msg(db, session_id, i + 1, role, "消息 \{i.to_string()}")
  }
}

///|
async test "压缩 /compact：摘要后单事务替换历史，用量记 slash:compact" {
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let (app, dir, session) = compact_app("compact-ok", listen)
  fill_history(app.db, session.id(), 10)
  let requests : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_compact_upstream(port, 200, "摘要内容", requests, 1)
    })
    @async.sleep(80)
    let ctx = make_ctx(app)
    let reply = @web-console.execute_slash_command(ctx, "/compact")
    assert_true(reply.contains("已压缩 4 条历史消息"))
    assert_eq(requests.length(), 1)
  })
  assert_eq(msg_count(app.db, session.id()), 7L)
  let summary = app.db.query_text(
    "SELECT content FROM messages WHERE session_id = '" +
    session.id() +
    "' AND role = 'system'",
  ) catch {
    _ => None
  }
  assert_eq(summary, Some("摘要内容"))
  let compressions = app.db.query_int("SELECT COUNT(*) FROM compressions") catch {
    _ => None
  }
  assert_eq(compressions, Some(1L))
  let usage = app.db.query_text(
    "SELECT task_id || ':' || status FROM llm_usage WHERE agent_id = 'yanzhi'",
  ) catch {
    _ => None
  }
  assert_eq(usage, Some("slash:compact:ok"))
  let usage_reply = @web-console.execute_slash_command(make_ctx(app), "/usage")
  assert_true(usage_reply.contains("压缩摘要：1 次"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "压缩 /compact：摘要失败时旧历史不动，短历史不调用模型" {
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let (app, dir, session) = compact_app("compact-fail", listen)
  fill_history(app.db, session.id(), 2)
  let requests : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_compact_upstream(port, 500, "", requests, 1)
    })
    @async.sleep(80)
    let ctx = make_ctx(app)
    let short = @web-console.execute_slash_command(ctx, "/compact")
    assert_eq(short, "历史太短，无需压缩")
    assert_eq(requests.length(), 0)
    fill_history(app.db, session.id(), 10)
    let reply = @web-console.execute_slash_command(ctx, "/compact")
    assert_eq(reply, "压缩失败，原有历史未改动")
    assert_eq(requests.length(), 1)
  })
  assert_eq(msg_count(app.db, session.id()), 10L)
  assert_eq(
    app.db.query_int("SELECT COUNT(*) FROM compressions") catch {
      _ => None
    },
    Some(0L),
  )
  assert_eq(
    app.db.query_text("SELECT task_id || ':' || status FROM llm_usage") catch {
      _ => None
    },
    Some("slash:compact:error"),
  )
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
