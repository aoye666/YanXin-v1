///|
async fn plugin_api_app(tag : String) -> (@web-console.ConsoleApp, String) {
  let dir = @fs.tmpdir(prefix="yanxin-console-plugin-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  let db = @storage.Db::open(dir + "/test.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @plugin-system.plugin_system_migration(),
    @plugin-system.plugin_storage_migration(),
    @plugin-system.plugin_config_schema_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  (@web-console.ConsoleApp::new(db, data_dir=dir), dir)
}

///|
async test "plugins API：安装 / 列表 / 启停 / 配置" {
  let (app, dir) = plugin_api_app("write")
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let cookie = "yanxin_session=" + token
  // 准备一个带完整 manifest 的插件源目录
  let src = @fs.tmpdir(prefix="yanxin-console-plugin-src-") catch {
    _ => fail("建插件源目录失败")
  }
  @fs.mkdir(src + "/bin", recursive=true, allow_exist=true) catch {
    _ => fail("建 bin 目录失败")
  }
  let manifest = Json::object({
    "id": Json::string("com.example.demo"),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string("1"),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/demo") }),
    "permissions": Json::array([Json::string("memory.read")]),
    "capabilities": Json::array([Json::string("tool")]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({
        "greeting": Json::object({ "type": Json::string("string") }),
      }),
    }),
  })
  @fs.write_file(
    src + "/manifest.json",
    @utf8.encode(manifest.stringify()),
  ) catch {
    _ => fail("写 manifest 失败")
  }
  @fs.write_file(
    src + "/bin/demo",
    @utf8.encode("#!/bin/sh\necho hi\n"),
    permission=493,
  ) catch {
    _ => fail("写 sidecar 失败")
  }
  // 安装
  let installed = @web-console.handle_api(
    app,
    "POST",
    "/api/plugins",
    Json::object({
      "id": Json::string("com.example.demo"),
      "source": Json::string(src),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("安装插件失败")
  }
  assert_eq(installed.status, 200)
  assert_true(installed.body.stringify().contains("com.example.demo"))
  assert_true(
    @fs.exists(dir + "/plugins/com.example.demo/bin/demo") catch { _ => false },
  )
  // 列表：注册表状态 + manifest 里的配置 schema
  let listed = @web-console.handle_api(
    app, "GET", "/api/plugins", Json::null(), cookie~,
  ) catch {
    _ => fail("插件列表失败")
  }
  let listed_text = listed.body.stringify()
  assert_true(listed_text.contains("com.example.demo"))
  assert_true(listed_text.contains("greeting"))
  assert_true(listed_text.contains("\"enabled\":true"))
  assert_true(listed_text.contains("\"status\":\"inactive\""))
  // 启停 + 配置写入
  let patched = @web-console.handle_api(
    app,
    "PATCH",
    "/api/plugins",
    Json::object({
      "id": Json::string("com.example.demo"),
      "enabled": Json::boolean(false),
      "config": Json::object({ "greeting": Json::string("你好") }),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("更新插件失败")
  }
  assert_eq(patched.status, 200)
  let listed2 = @web-console.handle_api(
    app, "GET", "/api/plugins", Json::null(), cookie~,
  ) catch {
    _ => fail("插件列表失败")
  }
  let listed2_text = listed2.body.stringify()
  assert_true(listed2_text.contains("\"enabled\":false"))
  assert_true(listed2_text.contains("你好"))
  // 再启用
  let enabled = @web-console.handle_api(
    app,
    "PATCH",
    "/api/plugins",
    Json::object({
      "id": Json::string("com.example.demo"),
      "enabled": Json::boolean(true),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("启用插件失败")
  }
  assert_eq(enabled.status, 200)
  let records = @plugin-system.list_plugins(app.db) catch { _ => [] }
  assert_eq(records.length(), 1)
  assert_eq(records[0].manifest().id(), "com.example.demo")
  app.db.close()
  @fs.rmdir(dir, recursive=true) catch { _ => () }
  @fs.rmdir(src, recursive=true) catch { _ => () }
}
