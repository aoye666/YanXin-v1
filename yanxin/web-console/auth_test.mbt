///|
async fn temp_db(tag : String) -> @storage.Db {
  let path = "/tmp/yanxin-console-\{tag}-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@web-console.console_migration()]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
async test "auth：密码哈希与校验" {
  let db = temp_db("auth")
  let store = @web-console.AuthStore::new(db)
  store.set_admin("admin", "s3cret") catch {
    _ => fail("设置管理员失败")
  }
  assert_true(
    store.verify("admin", "s3cret") catch {
      _ => fail("校验失败")
    },
  )
  assert_false(
    store.verify("admin", "wrong") catch {
      _ => fail("校验失败")
    },
  )
  assert_false(
    store.verify("nobody", "s3cret") catch {
      _ => fail("校验失败")
    },
  )
  db.close()
}

///|
async test "auth：会话创建与失效" {
  let db = temp_db("session")
  let store = @web-console.AuthStore::new(db)
  let token = store.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  assert_true(
    store.verify_session(token) catch {
      _ => fail("校验会话失败")
    },
  )
  store.delete_session(token) catch {
    _ => fail("删除会话失败")
  }
  assert_false(
    store.verify_session(token) catch {
      _ => fail("校验会话失败")
    },
  )
  db.close()
}

///|
async test "auth：登录限流 5 次锁定" {
  let db = temp_db("limit")
  let store = @web-console.AuthStore::new(db)
  assert_true(store.check_login_allowed("1.1.1.1"))
  for i = 0; i < 5; i = i + 1 {
    store.record_login_failure("1.1.1.1")
  }
  assert_false(store.check_login_allowed("1.1.1.1"))
  assert_true(store.check_login_allowed("2.2.2.2"))
  store.reset_login_failures("1.1.1.1")
  assert_true(store.check_login_allowed("1.1.1.1"))
  db.close()
}

///|
test "auth：Cookie 解析与构造" {
  let cookie = "a=1; yanxin_session=token123; b=2"
  assert_eq(
    @web-console.parse_cookie(cookie, "yanxin_session"),
    Some("token123"),
  )
  assert_eq(@web-console.parse_cookie(cookie, "nope"), None)
  let built = @web-console.build_session_cookie("token123")
  assert_true(built.contains("HttpOnly"))
  assert_true(built.contains("SameSite=Strict"))
}

///|
test "shell：导航包含工作台 6 入口与配置模式 5 组" {
  let html = @web-console.render_shell()
  for
    title in [
      "对话", "任务", "终端", "文件", "记忆", "定时", "总览", "Agent 与人格",
      "连接与模型", "能力", "系统",
    ] {
    assert_true(html.contains(title))
  }
  assert_false(html.contains("innerHTML"))
  assert_true(html.contains("/app.js"))
}

///|
test "router：路由匹配与安全头" {
  assert_eq(@web-console.match_route("GET", "/api/overview"), Some("overview"))
  assert_eq(@web-console.match_route("POST", "/api/login"), Some("login"))
  assert_eq(@web-console.match_route("GET", "/api/nope"), None)
  let headers = @web-console.security_headers()
  assert_true(headers.get("X-Frame-Options") is Some("DENY"))
  assert_true(headers.get("Content-Security-Policy") is Some(_))
}
