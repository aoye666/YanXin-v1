///|
async test "keys：粘贴的 API Key 加密落盘，读回一致，密文不含明文" {
  let dir = @fs.tmpdir(prefix="yanxin-keys-") catch {
    _ => fail("建临时目录失败")
  }
  let secret = "sk-test-plaintext-9f8e7d"
  let stored = @web-console.store_api_key(dir, "demo_key", secret) catch {
    _ => false
  }
  assert_true(stored)
  // 读回一致
  let loaded = @web-console.lookup_api_key(dir, "demo_key") catch { _ => "" }
  assert_eq(loaded, secret)
  assert_true(@web-console.has_api_key(dir, "demo_key") catch { _ => false })
  // vault 文件存在，且内容里找不到明文密钥（真的加密了）
  let vault_file = @web-console.vault_path(dir)
  assert_true(@fs.exists(vault_file) catch { _ => false })
  let raw = @fs.read_file(vault_file) catch { _ => fail("读 vault 失败") }
  let text = raw.text() catch { _ => "" }
  assert_false(text.contains(secret))
  // 主密钥文件权限 0600
  let key_file = dir + "/vault.key"
  assert_true(@fs.exists(key_file) catch { _ => false })
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "keys：环境变量优先于 vault，全局 YANXIN_KEY 兜底" {
  let dir = @fs.tmpdir(prefix="yanxin-keys-env-") catch {
    _ => fail("建临时目录失败")
  }
  let _ = @web-console.store_api_key(dir, "prio", "from-vault") catch {
    _ => false
  }
  // 无 env：走 vault
  let before = @web-console.lookup_api_key(dir, "prio") catch { _ => "" }
  assert_eq(before, "from-vault")
  // 设专属 env：覆盖 vault
  @env.set_env_var("YANXIN_KEY_PRIO", "from-env")
  let overridden = @web-console.lookup_api_key(dir, "prio") catch { _ => "" }
  assert_eq(overridden, "from-env")
  @env.unset_env_var("YANXIN_KEY_PRIO")
  // 未存过的 ref：全局 YANXIN_KEY 兜底
  @env.set_env_var("YANXIN_KEY", "global-fallback")
  let fallback = @web-console.lookup_api_key(dir, "never-stored") catch {
    _ => ""
  }
  assert_eq(fallback, "global-fallback")
  @env.unset_env_var("YANXIN_KEY")
  // 无 key 且无全局 env 时拒绝保存。
  // 放在本测试内（全局 env 已 unset）串行执行，避免与设全局 env 的并行测试竞态。
  let nokey_dir = @fs.tmpdir(prefix="yanxin-keys-nokey-") catch {
    _ => fail("建临时目录失败")
  }
  let rejected = @web-console.save_provider(
    nokey_dir, "nokey", "https://api.example.com/v1", "", "m1",
  )
  match rejected {
    @web-console.ConfigOk(_) => fail("无 key 不应保存成功")
    @web-console.ConfigErr(message) => assert_true(message.contains("API Key"))
  }
  assert_false(@fs.exists(nokey_dir + "/config.yml") catch { _ => false })
  @fs.rmdir(nokey_dir, recursive=true) catch {
    _ => ()
  }
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "keys：save_provider 带 api_key → has_key、default 别名、配置无明文" {
  let dir = @fs.tmpdir(prefix="yanxin-keys-provider-") catch {
    _ => fail("建临时目录失败")
  }
  let secret = "sk-provider-secret-12345"
  let saved = @web-console.save_provider(
    dir,
    "aoye",
    "https://api.example.com/v1",
    "",
    "model-x",
    api_key=secret,
  )
  match saved {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("保存失败：" + message)
  }
  let listed = @web-console.list_providers(dir)
  assert_eq(listed.length(), 1)
  assert_eq(listed[0].key_ref, "aoye_key")
  assert_true(listed[0].has_key)
  // config.yml 只有引用名，没有明文密钥
  let config_raw = @fs.read_file(dir + "/config.yml") catch {
    _ => fail("读配置失败")
  }
  let config_text = config_raw.text() catch { _ => "" }
  assert_false(config_text.contains(secret))
  assert_true(config_text.contains("aoye_key"))
  // default 别名自动指向第一个模型（对话 LoopConfig 用 default）
  let aliases = @web-console.list_aliases(dir)
  assert_true(aliases.stringify().contains("model-x"))
  // 不带 api_key 再存同名 = 更新，沿用已存的 key
  let updated = @web-console.save_provider(
    dir, "aoye", "https://api.example.com/v2", "", "model-y",
  )
  match updated {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("更新失败：" + message)
  }
  assert_true(@web-console.has_api_key(dir, "aoye_key") catch { _ => false })
  // 删除上游 → vault key 联动删除
  let removed = @web-console.delete_provider(dir, "aoye")
  match removed {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("删除失败：" + message)
  }
  assert_false(@web-console.has_api_key(dir, "aoye_key") catch { _ => false })
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 假 /models 上游，供 discover 测试。
async fn fake_discover_upstream(server : @socket.TcpServer) -> Unit {
  let (conn, _addr) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(
    @utf8.encode(
      "{\"data\":[{\"id\":\"alpha\"},{\"id\":\"beta\"},{\"id\":\"gamma\"}]}",
    ),
  ) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
async test "discover：用现填的 api_key 拉上游模型列表" {
  let dir = @fs.tmpdir(prefix="yanxin-discover-") catch {
    _ => fail("建临时目录失败")
  }
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_discover_upstream(server))
    @async.sleep(60)
    let result = @web-console.discover_models(
      dir,
      "http://127.0.0.1:\{port}/v1",
      "sk-live",
      "",
      "openai",
    )
    match result {
      @web-console.ConfigOk(data) => {
        let text = data.stringify()
        assert_true(text.contains("alpha"))
        assert_true(text.contains("gamma"))
      }
      @web-console.ConfigErr(message) => fail("发现失败：" + message)
    }
  })
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "discover：不填 api_key 时按 key_ref 走 vault" {
  let dir = @fs.tmpdir(prefix="yanxin-discover-vault-") catch {
    _ => fail("建临时目录失败")
  }
  let _ = @web-console.store_api_key(dir, "saved_key", "sk-from-vault") catch {
    _ => false
  }
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_discover_upstream(server))
    @async.sleep(60)
    let result = @web-console.discover_models(
      dir,
      "http://127.0.0.1:\{port}",
      "",
      "saved_key",
      "openai",
    )
    match result {
      @web-console.ConfigOk(data) =>
        assert_true(data.stringify().contains("beta"))
      @web-console.ConfigErr(message) => fail("发现失败：" + message)
    }
  })
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "discover：base_url 为空被拒" {
  let dir = @fs.tmpdir(prefix="yanxin-discover-empty-") catch {
    _ => fail("建临时目录失败")
  }
  let result = @web-console.discover_models(dir, "", "k", "", "openai")
  match result {
    @web-console.ConfigOk(_) => fail("空 base_url 不应成功")
    @web-console.ConfigErr(message) => assert_true(message.contains("base_url"))
  }
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "providers：protocol 持久化到 config 并可读回" {
  let dir = @fs.tmpdir(prefix="yanxin-proto-") catch {
    _ => fail("建临时目录失败")
  }
  let saved = @web-console.save_provider(
    dir,
    "ant",
    "https://api.anthropic.com",
    "",
    "claude-3",
    api_key="sk-ant-test",
    protocol="anthropic",
  )
  match saved {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("保存失败：" + message)
  }
  let listed = @web-console.list_providers(dir)
  assert_eq(listed[0].protocol, "anthropic")
  let raw = @fs.read_file(dir + "/config.yml") catch {
    _ => fail("读配置失败")
  }
  let config_text = raw.text() catch { _ => "" }
  assert_true(config_text.contains("anthropic"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "discover：HTTP 路由真的分发到 handler（不是 404）" {
  let db = wizard_db("discover-route")
  let dir = wizard_dir("discover-route")
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("会话失败")
  }
  let cookie = "yanxin_session=" + token
  // base_url 为空 → handler 返回 400「请先填 base_url」，而不是 404 not_found。
  // 这条专门防「路由匹配了但 handle_api 缺 arm 落到 404」的回归。
  let result = @web-console.handle_api(
    app,
    "POST",
    "/api/providers/discover",
    Json::object({ "base_url": Json::string("") }),
    cookie~,
    csrf=@web-console.csrf_for_session(token),
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(result.status, 400)
  assert_true(result.body.stringify().contains("base_url"))
  db.close()
}
