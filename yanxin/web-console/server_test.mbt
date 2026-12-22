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
test "前端：终端页走 WebSocket 渲染，不再请求不存在的 /api/terminal" {
  let js = @web-console.app_js()
  // show() 对 terminal 特判，直接渲染 WS 终端
  assert_true(js.contains("page === 'terminal'"))
  assert_true(js.contains("renderTerminal"))
  assert_true(js.contains("/ws/terminal"))
  // 离开页面时清理 WS 与轮询，避免泄漏
  assert_true(js.contains("__termCleanup"))
}

///|
async test "terminal WS：未认证 401；认证后未知会话 / 未知 op 按协议回错" {
  let app = @web-console.ConsoleApp::new(temp_db("ws-term"))
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      // 第一次连接：未认证普通 GET → 401；第二次：认证后的真 WS
      @web-console.serve_once(app, server) catch {
        _ => ()
      }
      @web-console.serve_once(app, server) catch {
        _ => ()
      }
    })
    @async.sleep(50)
    let (resp, _body) = @http.get("http://127.0.0.1:\{port}/ws/terminal") catch {
      _ => fail("未认证请求失败")
    }
    assert_eq(resp.code, 401)
    let token = app.auth.create_session("admin") catch {
      _ => fail("创建会话失败")
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("cookie")] = "yanxin_session=" + token
    let ws = @websocket.Conn::connect(
      "ws://127.0.0.1:\{port}/ws/terminal",
      headers~,
    ) catch {
      _ => fail("WS 连接失败")
    }
    ws.send_text("{\"op\":\"read\",\"id\":\"nope\"}")
    let missing = ws.recv().read_all().text()
    // WS 层 read 对不存在的会话吞错回空串（轮询友好），bridge 层才报错
    assert_true(missing.contains("\"ok\":true"))
    ws.send_text("{\"op\":\"whatever\"}")
    let unknown = ws.recv().read_all().text()
    assert_true(unknown.contains("unknown_op"))
    // spawn 响应必须带 ok 字段（成功 {ok,data:{id,pid}} / 失败 {ok:false,error}），
    // 不能回裸 {id,pid}——PTY 在沙箱里不可用，这里只断言协议形状。
    ws.send_text("{\"op\":\"spawn\",\"cmd\":\"bash\"}")
    let spawned = ws.recv().read_all().text()
    assert_true(spawned.contains("\"ok\":"))
    ws.close()
  })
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
async test "server：未登录返回登录页；已登录但向导未完成跳 /wizard；完成后返回外壳" {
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
  // 向导未完成 → 302 跳 /wizard
  let pending = @web-console.handle_http_request(
    app, "GET", "/", auth_headers, "",
  ) catch {
    _ => fail("处理失败")
  }
  assert_eq(pending.status, 302)
  assert_eq(pending.location, Some("/wizard"))
  // 标记完成后才允许进工作台
  @web-console.write_pref(app.db, @web-console.wizard_completed_key(), "1")
  let authed = @web-console.handle_http_request(
    app, "GET", "/", auth_headers, "",
  ) catch {
    _ => fail("处理失败")
  }
  assert_eq(authed.status, 200)
  assert_true(authed.body.contains("工作台"))
  assert_true(authed.body.contains("配置模式"))
  assert_false(authed.body.contains("login-form"))
  // CSRF meta 必须渲染出来，否则浏览器写操作会 403
  assert_true(authed.body.contains("csrf-token"))
}

///|
async test "server：/wizard 未登录跳登录页，已登录渲染六步表单" {
  let app = @web-console.ConsoleApp::new(temp_db("http-wizard"))
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let headers : @http.Headers = Map([])
  let anon = @web-console.handle_http_request(
    app, "GET", "/wizard", headers, "",
  ) catch {
    _ => fail("处理失败")
  }
  assert_eq(anon.status, 302)
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let auth_headers : @http.Headers = Map([])
  auth_headers[@http.CaseInsensitiveString("cookie")] = "yanxin_session=" +
    token
  let page = @web-console.handle_http_request(
    app, "GET", "/wizard", auth_headers, "",
  ) catch {
    _ => fail("处理失败")
  }
  assert_eq(page.status, 200)
  assert_true(page.body.contains("初始化研心"))
  assert_true(page.body.contains("csrf-token"))
  assert_true(page.body.contains("/app.js"))
  // CSRF meta 里必须是派生值，不能是 session token 本身
  assert_false(page.body.contains("content=\"" + token + "\""))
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
async test "server：SSE 认证后订阅真实日志事件" {
  let db = temp_db("sse")
  let dir = @fs.tmpdir(prefix="yanxin-console-sse-") catch {
    _ => fail("建临时目录失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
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
    let (response, reader) = @http.get_stream(
      "http://127.0.0.1:\{port}/api/events/logs",
      headers~,
    ) catch {
      _ => fail("SSE 请求失败")
    }
    assert_eq(response.code, 200)
    let mut transcript = ""
    for ;; {
      let line = reader.read_until("\n") catch { _ => break }
      match line {
        None => break
        Some(raw) => {
          transcript = transcript + raw
          if transcript.contains("event: connected") {
            break
          }
        }
      }
    }
    assert_true(transcript.contains("event: connected"))
    // 真实事件源：append_log 写入后会 publish 到 logs 频道
    @web-console.append_log(dir, "info", "test", "sse-真正事件") catch {
      _ => ()
    }
    let mut got_log = false
    for _i = 0; _i < 20; _i = _i + 1 {
      let line = reader.read_until("\n") catch { _ => break }
      match line {
        None => break
        Some(raw) => {
          transcript = transcript + raw
          if transcript.contains("sse-真正事件") && transcript.contains("event: log") {
            got_log = true
            break
          }
        }
      }
    }
    assert_true(got_log)
    reader.close()
  })
  // 客户端断开 / 任务组结束后订阅被清理，服务端不泄漏订阅者
  assert_eq(@web-console.sse_hub_for(dir).subscriber_count("logs"), 0)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
test "shell：移动端侧边抽屉（☰ 按钮 + 遮罩 + 滑入滑出 CSS/JS）" {
  let html = @web-console.render_shell(csrf="x")
  // 顶栏有切换按钮、body 有遮罩
  assert_true(html.contains("id=\"nav-toggle\""))
  assert_true(html.contains("id=\"scrim\""))
  // 抽屉 CSS：默认滑出、open 滑入、遮罩开关
  assert_true(html.contains(".sidebar.open{transform:translateX(0)}"))
  assert_true(html.contains("translateX(-105%)"))
  assert_true(html.contains(".scrim.on{display:block}"))
  // 桌面隐藏切换按钮
  assert_true(html.contains(".nav-toggle{display:none}"))
  // JS 接线：开 / 关 / 选中后收起
  let js = @web-console.app_js()
  assert_true(js.contains("const closeNav"))
  assert_true(js.contains("const openNav"))
  assert_true(js.contains("navToggle"))
  // 移动端宽表改卡片式：renderTable 双结构 + CSS 切换
  assert_true(js.contains("row-card"))
  assert_true(js.contains("'cards'"))
  assert_true(html.contains(".cards{display:none}"))
  assert_true(html.contains(".tbl{display:none}"))
  // 对话页为聊天界面 + 流式端点
  assert_true(js.contains("renderDialogue"))
  assert_true(js.contains("/api/chat/stream"))
  assert_true(js.contains("chat-log"))
  assert_true(html.contains(".msg.user"))
  // 思维链可折叠（details/summary + think 帧）
  assert_true(js.contains("ev === 'think'"))
  assert_true(js.contains("已思考"))
  assert_true(html.contains(".think-body"))
  // 对话页：模型选择器 + 新对话真的开新会话
  assert_true(js.contains("chat-model"))
  assert_true(js.contains("loadModels"))
  assert_true(js.contains("new_session: forceNew"))
  assert_true(js.contains("session_id: sessionId"))
  // 上游（账号池）可编辑：列表行带编辑/重新拉取，编辑器有模型行与发现模型
  assert_true(js.contains("renderProviders"))
  assert_true(js.contains("openProviderEditor"))
  assert_true(js.contains("重新拉取"))
  assert_true(js.contains("model-row"))
  assert_true(js.contains("/api/providers/discover"))
  // 文件管理器：预览/编辑/新建/删除 + 目录标记
  assert_true(js.contains("renderFiles"))
  assert_true(js.contains("/api/files/write"))
  assert_true(js.contains("/api/files/read"))
  assert_true(html.contains(".fm-row"))
}

///|
async test "files：写/读/建目录/删除 + is_dir 标记 + 越界拒绝" {
  let ws = @fs.tmpdir(prefix="yanxin-fm-") catch {
    _ => fail("建临时目录失败")
  }
  // 写 + 读
  @web-console.write_file(ws, "a.txt", "你好") catch {
    _ => fail("写文件失败")
  }
  let text = @web-console.read_file(ws, "a.txt") catch {
    _ => fail("读文件失败")
  }
  assert_eq(text, "你好")
  // 建目录 + list is_dir
  @web-console.make_dir(ws, "sub") catch {
    _ => fail("建目录失败")
  }
  let entries = @web-console.list_files(ws, ".") catch {
    _ => fail("列目录失败")
  }
  let mut saw_dir = false
  let mut saw_file = false
  for e in entries {
    let name = match e {
      Object(m) =>
        match m.get("name") {
          Some(String(s)) => s
          _ => ""
        }
      _ => ""
    }
    let is_dir = match e {
      Object(m) =>
        match m.get("is_dir") {
          Some(True) => true
          _ => false
        }
      _ => false
    }
    if name == "sub" && is_dir {
      saw_dir = true
    }
    if name == "a.txt" && !is_dir {
      saw_file = true
    }
  }
  assert_true(saw_dir)
  assert_true(saw_file)
  // 越界写拒绝
  let escaped = try {
    @web-console.write_file(ws, "../evil.txt", "x") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(escaped, "rejected")
  // 删除文件 + 目录
  @web-console.delete_path(ws, "a.txt") catch {
    _ => fail("删文件失败")
  }
  @web-console.delete_path(ws, "sub") catch {
    _ => fail("删目录失败")
  }
  assert_false(@fs.exists(ws + "/a.txt") catch { _ => false })
  assert_false(@fs.exists(ws + "/sub") catch { _ => false })
  @fs.rmdir(ws, recursive=true) catch {
    _ => ()
  }
}

///|
test "url_decode：%2F 嵌套路径 / 中文 / 加号" {
  assert_eq(@web-console.url_decode("agents%2Ffmtest"), "agents/fmtest")
  assert_eq(@web-console.url_decode("%E4%BD%A0%E5%A5%BD"), "你好")
  assert_eq(@web-console.url_decode("a+b"), "a b")
  assert_eq(@web-console.url_decode("plain"), "plain")
}
