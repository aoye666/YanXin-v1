///|
async test "a2a：jsonrpc 缺失或不是 2.0 时按 -32600 拒绝" {
  let (app, _cookie, _csrf) = cap_app("a2a-jsonrpc")
  let missing = @web-console.handle_a2a_rpc(
    app,
    Json::object({
      "id": Json::number(1),
      "method": Json::string("message/send"),
    }).stringify(),
    "https://host.example.com",
  ) catch {
    _ => fail("A2A 调用失败")
  }
  assert_true(missing.stringify().contains("-32600"))
  let wrong = @web-console.handle_a2a_rpc(
    app,
    Json::object({
      "jsonrpc": Json::string("1.0"),
      "id": Json::number(2),
      "method": Json::string("message/send"),
    }).stringify(),
    "https://host.example.com",
  ) catch {
    _ => fail("A2A 调用失败")
  }
  assert_true(wrong.stringify().contains("-32600"))
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "a2a：未带 token 401；token 为空也拒绝；控制台会话仍可用" {
  // 1) 有合法 token：不带 token 401，带 token 进入 RPC
  let (app, _cookie, _csrf) = cap_app("a2a-401")
  let token = @web-console.ensure_a2a_token(app.data_dir) catch { _ => "" }
  assert_true(token != "")
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let body = Json::object({
    "jsonrpc": Json::string("2.0"),
    "id": Json::number(1),
    "method": Json::string("tasks/get"),
    "params": Json::object({}),
  }).stringify()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      @web-console.serve_once(app, server) catch { _ => () }
      @web-console.serve_once(app, server) catch { _ => () }
    })
    @async.sleep(50)
    let url = "http://127.0.0.1:\{port}/a2a"
    let (no_token, _) = @http.post(url, body) catch {
      _ => fail("A2A 请求失败")
    }
    assert_eq(no_token.code, 401)
    let headers : @http.Headers = Map([])
    headers[@http.CaseInsensitiveString("x-a2a-token")] = token
    let (with_token, reply) = @http.post(url, body, headers~) catch {
      _ => fail("A2A 请求失败")
    }
    assert_eq(with_token.code, 200)
    assert_true(reply.text().contains("-32601"))
  })
  // 2) token 生成失败（数据目录不可写）：空 token 绝不能放行；会话 Cookie 仍可用
  let base = @fs.tmpdir(prefix="yanxin-console-a2a-empty-") catch {
    _ => fail("建临时目录失败")
  }
  let bad_dir = base + "/not-a-dir"
  let db = @storage.Db::open(base + "/empty.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [@web-console.console_migration()]) catch {
    _ => fail("迁移失败")
  }
  let empty_app = @web-console.ConsoleApp::new(db, data_dir=bad_dir)
  empty_app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let server2 = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port2 = server2.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      @web-console.serve_once(empty_app, server2) catch { _ => () }
      @web-console.serve_once(empty_app, server2) catch { _ => () }
    })
    @async.sleep(50)
    let url = "http://127.0.0.1:\{port2}/a2a"
    let (anonymous, _) = @http.post(url, body) catch {
      _ => fail("A2A 请求失败")
    }
    assert_eq(anonymous.code, 401)
    let session = empty_app.auth.create_session("admin") catch {
      _ => fail("创建会话失败")
    }
    let headers : @http.Headers = Map([])
    headers[@http.CaseInsensitiveString("cookie")] = "yanxin_session=" +
      session
    let (with_cookie, _) = @http.post(url, body, headers~) catch {
      _ => fail("A2A 请求失败")
    }
    assert_eq(with_cookie.code, 200)
  })
  db.close()
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}
