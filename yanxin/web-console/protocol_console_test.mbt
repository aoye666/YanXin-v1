///|
async test "providers：协议别名归一（gemini→google），未知协议拒绝" {
  let dir = @fs.tmpdir(prefix="yanxin-proto-") catch {
    _ => fail("建临时目录失败")
  }
  let saved = @web-console.save_provider(
    dir,
    "gem",
    "https://generativelanguage.googleapis.com/v1beta",
    "",
    "gemini-2.0-flash",
    api_key="goog-secret",
    protocol="gemini",
  )
  match saved {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("保存失败：" + message)
  }
  let listed = @web-console.list_providers(dir)
  assert_eq(listed.length(), 1)
  assert_eq(listed[0].protocol, "google")
  // 未知协议：拒绝且不落盘新条目
  let bad = @web-console.save_provider(
    dir,
    "bad",
    "https://x.example/v1",
    "",
    "m",
    api_key="k",
    protocol="whatever",
  )
  match bad {
    @web-console.ConfigOk(_) => fail("未知协议不应通过")
    @web-console.ConfigErr(message) =>
      assert_true(message.contains("未知协议"))
  }
  assert_eq(@web-console.list_providers(dir).length(), 1)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "providers：四个规范协议都能保存并读回" {
  let dir = @fs.tmpdir(prefix="yanxin-proto-all-") catch {
    _ => fail("建临时目录失败")
  }
  for protocol in ["openai", "openai-responses", "anthropic", "google"] {
    let saved = @web-console.save_provider(
      dir,
      "p-" + protocol,
      "https://x.example/v1",
      "",
      "m",
      api_key="secret-" + protocol,
      protocol~,
    )
    match saved {
      @web-console.ConfigOk(_) => ()
      @web-console.ConfigErr(message) =>
        fail("保存 " + protocol + " 失败：" + message)
    }
  }
  let listed = @web-console.list_providers(dir)
  assert_eq(listed.length(), 4)
  for view in listed {
    assert_eq(view.protocol, view.name[2:].to_owned())
  }
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "discover：未知协议直接拒绝" {
  let dir = @fs.tmpdir(prefix="yanxin-proto-disc-") catch {
    _ => fail("建临时目录失败")
  }
  let result = @web-console.discover_models(
    dir, "https://x.example/v1", "k", "", "whatever",
  )
  match result {
    @web-console.ConfigOk(_) => fail("未知协议不应通过")
    @web-console.ConfigErr(message) =>
      assert_true(message.contains("未知协议"))
  }
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "wizard：model 步带协议，写进 provider 配置" {
  let db = wizard_db("proto")
  let dir = wizard_dir("proto")
  let auth = @web-console.AuthStore::new(db)
  let step = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "model",
    Json::object({
      "name": Json::string("ant"),
      "base_url": Json::string("https://api.anthropic.com/v1"),
      "models": Json::string("claude-sonnet-4"),
      "api_key": Json::string("sk-ant-test"),
      "protocol": Json::string("anthropic"),
    }),
  )
  match step {
    @web-console.WizardOk(_) => ()
    @web-console.WizardErr(message) => fail("model 步失败：" + message)
  }
  let listed = @web-console.list_providers(dir)
  assert_eq(listed.length(), 1)
  assert_eq(listed[0].protocol, "anthropic")
  db.close()
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
