///|
async fn temp_chat_db(tag : String) -> @storage.Db {
  let path = "/tmp/yanxin-chat-\{tag}-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
let fake_chat_reply : String =
  #|{"choices":[{"message":{"content":"我在听"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":3}}

///|
async fn fake_chat_upstream(port : @socket.TcpServer) -> Unit {
  let (conn, _addr) = port.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let parsed = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let _ = parsed
  let _body = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(fake_chat_reply)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
async test "chat：未配置 provider 报 no_provider" {
  let db = temp_chat_db("noprovider")
  let dir = "/tmp/yanxin-chat-dir-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => ()
  }
  let outcome = try {
    let value = @web-console.send_message(db, dir, "a1", "web", "你好") catch {
      e => raise e
    }
    ignore(value)
    "sent"
  } catch {
    @web-console.ChatError(message~) => message
    _ => "unexpected"
  }
  assert_eq(outcome, "no_provider")
  db.close()
}

///|
async test "chat：配置 provider 后跑通一次对话（假上游）" {
  let db = temp_chat_db("full")
  let dir = "/tmp/yanxin-chat-full-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => ()
  }
  let agent = @agent-engine.Agent::create(db, dir, "a1", "研志") catch {
    _ => fail("建 Agent 失败")
  }
  assert_eq(agent.id(), "a1")
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let config_text = "llm:\n" +
    "  providers:\n" +
    "    - name: fake\n" +
    "      base_url: http://127.0.0.1:" +
    listen.to_string() +
    "/v1\n" +
    "      key_ref: fake\n" +
    "      models: [\"m1\"]\n" +
    "  models:\n" +
    "    default:\n" +
    "      - provider: fake\n" +
    "        model: m1\n"
  @fs.write_file(dir + "/config.yml", @utf8.encode(config_text)) catch {
    _ => fail("写配置失败")
  }
  // L10 起：空 key 不再发上游请求，假上游测试也要在 vault 里放一个 key。
  let stored = @web-console.store_api_key(dir, "fake", "test-key") catch {
    _ => false
  }
  assert_true(stored)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_chat_upstream(port))
    @async.sleep(80)
    let sent = @web-console.send_message(db, dir, "a1", "web", "你好") catch {
      @web-console.ChatError(message~) => fail("对话失败：" + message)
      _ => fail("意外错误")
    }
    assert_eq(sent.content, "我在听")
    assert_true(sent.session_id != "")
  })
  db.close()
}

///|
/// 假上游把收到的 Authorization 头原样当作回复内容返回，
/// 用来证明「控制台粘贴的 key → 加密 vault → 对话请求头」整条链路真的通了。
async fn echo_auth_upstream(port : @socket.TcpServer) -> Unit {
  let (conn, _addr) = port.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let parsed = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let auth = match
    parsed.headers.get(@http.CaseInsensitiveString("authorization")) {
    Some(value) => value
    None => "<no-auth>"
  }
  let _body = sc.read_all() catch { _ => @utf8.encode("") }
  let reply = Json::object({
    "choices": Json::array([
      Json::object({
        "message": Json::object({ "content": Json::string(auth) }),
        "finish_reason": Json::string("stop"),
      }),
    ]),
    "usage": Json::object({
      "prompt_tokens": Json::number(1.0),
      "completion_tokens": Json::number(1.0),
    }),
  }).stringify()
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(reply)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
async test "chat：Authorization 头真的带上了 vault 里的 key" {
  let db = temp_chat_db("auth")
  let dir = @fs.tmpdir(prefix="yanxin-chat-auth-") catch {
    _ => fail("建临时目录失败")
  }
  let agent = @agent-engine.Agent::create(db, dir, "a1", "研志") catch {
    _ => fail("建 Agent 失败")
  }
  assert_eq(agent.id(), "a1")
  let secret = "{{SECRET_tj6i3m56}}"
  let stored = @web-console.store_api_key(dir, "fake_key", secret) catch {
    _ => false
  }
  assert_true(stored)
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let saved = @web-console.save_provider(
    dir,
    "fake",
    "http://127.0.0.1:" + listen.to_string() + "/v1",
    "fake_key",
    "m1",
  )
  match saved {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("保存上游失败：" + message)
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => echo_auth_upstream(port))
    @async.sleep(80)
    let sent = @web-console.send_message(db, dir, "a1", "web", "你好") catch {
      @web-console.ChatError(message~) => fail("对话失败：" + message)
      _ => fail("意外错误")
    }
    assert_eq(sent.content, "Bearer " + secret)
  })
  db.close()
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// M2：对话结束后写回策略真正接入 send_message，事实可召回且 source_ref 可溯源。
async test "M2：对话结束写回记忆，source_ref 指向真实会话" {
  let path = "/tmp/yanxin-chat-m2-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
    @memory.memory_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let dir = @fs.tmpdir(prefix="yanxin-chat-m2-") catch {
    _ => fail("建临时目录失败")
  }
  let agent = @agent-engine.Agent::create(db, dir, "a1", "研志") catch {
    _ => fail("建 Agent 失败")
  }
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let config_text = "llm:\n" +
    "  providers:\n" +
    "    - name: fake\n" +
    "      base_url: http://127.0.0.1:" +
    listen.to_string() +
    "/v1\n" +
    "      key_ref: fake\n" +
    "      models: [\"m1\"]\n" +
    "  models:\n" +
    "    default:\n" +
    "      - provider: fake\n" +
    "        model: m1\n"
  @fs.write_file(dir + "/config.yml", @utf8.encode(config_text)) catch {
    _ => fail("写配置失败")
  }
  let stored = @web-console.store_api_key(dir, "fake", "test-key") catch {
    _ => false
  }
  assert_true(stored)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_chat_upstream(port))
    @async.sleep(80)
    let sent = @web-console.send_message(db, dir, "a1", "web", "记住我喜欢猫") catch {
      @web-console.ChatError(message~) => fail("对话失败：" + message)
      _ => fail("意外错误")
    }
    assert_eq(sent.content, "我在听")
    let bucket = @memory.Bucket::get_or_create(
      db,
      agent.id(),
      @memory.Scope::Agent,
      agent.id(),
    ) catch {
      _ => fail("打开记忆桶失败")
    }
    let hits = @memory.recall(
      db,
      @memory.RecallRequest::new(bucket, @memory.RecallScene::Direct, "猫"),
    ) catch {
      _ => fail("召回失败")
    }
    assert_true(hits.length() > 0)
    assert_true(hits[0].item.content().contains("猫"))
    assert_true(hits[0].item.source_ref().contains(sent.session_id))
    assert_eq(hits[0].item.source(), "conversation")
  })
  db.close()
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
