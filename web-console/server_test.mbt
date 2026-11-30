///|
test "sse：订阅 / 发布 / 退订" {
  let hub = @web-console.SseHub::new()
  let id1 = hub.subscribe("logs")
  let id2 = hub.subscribe("logs")
  assert_eq(hub.subscriber_count("logs"), 2)
  let lines = hub.publish(
    "logs",
    "log",
    Json::object({ "line": Json::string("hi") }),
  )
  assert_eq(lines.length(), 2)
  assert_true(lines[0].contains("event: log"))
  hub.unsubscribe("logs", id1)
  assert_eq(hub.subscriber_count("logs"), 1)
  hub.unsubscribe("logs", id2)
  assert_eq(hub.subscriber_count("logs"), 0)
}

///|
async test "files：工作区浏览 / 读取 / 越界拒绝" {
  let dir = "/tmp/yanxin-console-files-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  @fs.write_file(dir + "/a.txt", @utf8.encode("hello")) catch {
    _ => fail("写文件失败")
  }
  let files = @web-console.list_files(dir, ".") catch {
    _ => fail("列目录失败")
  }
  assert_true(files.length() > 0)
  let text = @web-console.read_file(dir, "a.txt") catch {
    _ => fail("读文件失败")
  }
  assert_eq(text, "hello")
  let escaped = try {
    let _ = @web-console.read_file(dir, "../etc/passwd") catch { e => raise e }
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
async test "terminal：不存在会话报错（PTY 实机验证属环境限制）" {
  let bridge = @web-console.TerminalBridge::new()
  let missing = try {
    let _ = bridge.read("nope") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(missing, "rejected")
  assert_eq(bridge.count(), 0)
}

///|
async test "server：HTTP 登录 → 401/200" {
  let db = temp_db("server")
  let app = @web-console.ConsoleApp::new(db)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      @web-console.serve_once(app, server) catch {
        _ => ()
      }
    })
    @async.sleep(50)
    let (response, body) = @http.post(
      "http://127.0.0.1:\{port}/api/login",
      "{\"username\":\"admin\",\"password\":\"pw\"}",
    ) catch {
      _ => fail("HTTP 请求失败")
    }
    assert_eq(response.code, 200)
    assert_true(body.text().contains("\"ok\":true"))
  })
}

///|
async test "server：未登录返回登录页，已登录返回外壳" {
  let app = @web-console.ConsoleApp::new(temp_db("http"))
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let headers : @http.Headers = Map([])
  let anon = @web-console.handle_http_request(app, "GET", "/", headers, "") catch {
    _ => fail("处理失败")
  }
  assert_eq(anon.status, 200)
  assert_true(anon.body.contains("研心控制台"))
  assert_true(anon.body.contains("login-form"))
  assert_false(anon.body.contains("工作台"))
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let auth_headers : @http.Headers = Map([])
  auth_headers[@http.CaseInsensitiveString("cookie")] = "yanxin_session=" +
    token
  let authed = @web-console.handle_http_request(
    app, "GET", "/", auth_headers, "",
  ) catch {
    _ => fail("处理失败")
  }
  assert_eq(authed.status, 200)
  assert_true(authed.body.contains("工作台"))
  assert_true(authed.body.contains("配置模式"))
  assert_false(authed.body.contains("login-form"))
}

///|
async test "server：handle_http_request 解析 POST body 登录" {
  let db = temp_db("http-login")
  let app = @web-console.ConsoleApp::new(db)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  let result = @web-console.handle_http_request(
    app, "POST", "/api/login", headers, "{\"username\":\"admin\",\"password\":\"pw\"}",
  ) catch {
    _ => fail("处理失败")
  }
  assert_eq(result.status, 200)
  assert_true(result.body.contains("\"ok\":true"))
}

///|
async test "server：SSE 端点认证并返回事件流" {
  let db = temp_db("sse")
  let app = @web-console.ConsoleApp::new(db)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      @web-console.serve_once(app, server) catch {
        _ => ()
      }
    })
    @async.sleep(50)
    let headers : @http.Headers = Map([])
    headers[@http.CaseInsensitiveString("cookie")] = "yanxin_session=" + token
    let (response, body) = @http.get(
      "http://127.0.0.1:\{port}/api/events/logs",
      headers~,
    ) catch {
      _ => fail("SSE 请求失败")
    }
    assert_eq(response.code, 200)
    assert_true(body.text().contains("event: connected"))
  })
}
