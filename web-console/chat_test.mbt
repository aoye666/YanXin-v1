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
