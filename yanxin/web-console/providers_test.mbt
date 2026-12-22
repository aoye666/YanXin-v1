///|
async test "providers：写入 config.yml 后可读回，且能被网关解析器解析" {
  let dir = @fs.tmpdir(prefix="yanxin-provider-") catch {
    _ => fail("建临时目录失败")
  }
  let saved = @web-console.save_provider(
    dir,
    "default",
    "https://api.example.com/v1",
    "example_key",
    "model-a, model-b",
    api_key="test-secret-abc",
  )
  match saved {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("保存失败：" + message)
  }
  assert_true(@fs.exists(dir + "/config.yml") catch { _ => false })
  let listed = @web-console.list_providers(dir)
  assert_eq(listed.length(), 1)
  assert_eq(listed[0].name, "default")
  assert_eq(listed[0].models.length(), 2)
  // 网关自己的解析器必须能吃下这份配置
  let raw = @config.load_yaml_file(dir + "/config.yml") catch {
    _ => fail("读回失败")
  }
  let parsed = @llm-gateway.parse_gateway_config(raw) catch {
    _ => fail("网关解析失败")
  }
  assert_eq(parsed.providers.length(), 1)
  // 同名再存 = 更新，不产生重复
  let again = @web-console.save_provider(
    dir, "default", "https://api.example.com/v2", "example_key", "model-c",
  )
  match again {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("更新失败：" + message)
  }
  let updated = @web-console.list_providers(dir)
  assert_eq(updated.length(), 1)
  assert_eq(updated[0].base_url, "https://api.example.com/v2")
  assert_eq(updated[0].models[0], "model-c")
  // 删除
  let removed = @web-console.delete_provider(dir, "default")
  match removed {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("删除失败：" + message)
  }
  assert_eq(@web-console.list_providers(dir).length(), 0)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "providers：参数缺失被拒，且不写文件" {
  let dir = @fs.tmpdir(prefix="yanxin-provider-bad-") catch {
    _ => fail("建临时目录失败")
  }
  let cases : Array[(String, String, String, String)] = [
    ("", "https://x", "k", "m"),
    ("p", "", "k", "m"),
    ("p", "https://x", "", "m"),
    ("p", "https://x", "k", ""),
  ]
  for item in cases {
    let (name, url, key_ref, models) = item
    let result = @web-console.save_provider(dir, name, url, key_ref, models)
    match result {
      @web-console.ConfigOk(_) => fail("非法参数不应通过")
      @web-console.ConfigErr(_) => ()
    }
  }
  assert_false(@fs.exists(dir + "/config.yml") catch { _ => false })
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "providers：编辑删掉模型后，default 别名改指当前第一个模型" {
  let dir = @fs.tmpdir(prefix="yanxin-alias-edit-") catch {
    _ => fail("建临时目录失败")
  }
  ignore(
    @web-console.save_provider(
      dir,
      "aoye",
      "https://api.example.com/v1",
      "",
      "m-a, m-b",
      api_key="k",
    ),
  )
  // 删掉 m-a，只留 m-b：别名不能继续指向 m-a
  let saved = @web-console.save_provider(
    dir, "aoye", "https://api.example.com/v1", "", "m-b",
  )
  match saved {
    @web-console.ConfigOk(_) => ()
    @web-console.ConfigErr(message) => fail("保存失败：" + message)
  }
  let aliases = @web-console.list_aliases(dir).stringify()
  assert_true(aliases.contains("m-b"))
  assert_false(aliases.contains("m-a"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
