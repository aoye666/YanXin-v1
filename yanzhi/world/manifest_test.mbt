///|
test "world manifest：通过 plugin-system 校验" {
  let manifest = @world.build_manifest()
  let text = manifest.stringify()
  let parsed = @plugin-system.parse_manifest(text, "/tmp/plugins/world") catch {
    _ => fail("world manifest 未被 plugin-system 接受")
  }
  assert_eq(parsed.id(), "yanzhi.world")
  assert_eq(parsed.version(), "0.1.0")
  assert_eq(parsed.api_version(), "1")
  assert_eq(parsed.entry(), "bin/world")
  assert_eq(parsed.plugin_type(), "native")
  // 权限最小化：世界事件写记忆 + 状态落插件存储
  assert_true(parsed.has_permission("memory.write"))
  assert_true(parsed.has_permission("storage.write"))
  assert_false(parsed.has_permission("message.send"))
  assert_true(parsed.capabilities().contains("tool"))
  assert_true(parsed.capabilities().contains("event"))
  assert_true(parsed.capabilities().contains("ui"))
  // 额外字段保留，控制台据此显示默认启停状态
  assert_true(text.contains("\"enabled\":true"))
  assert_true(text.contains("\"package\":\"yanzhi\""))
  // configSchema 不是空 properties（控制台能生成配置表单）
  assert_true(parsed.config_schema().contains("tickSeconds"))
  // Y2：世界页 iframe 元数据（iframe + postMessage）
  let pages = @sidecar.json_field(manifest, "consolePages")
  match pages {
    Array(items) => {
      assert_eq(items.length(), 1)
      assert_eq(@sidecar.json_string(items[0], "id"), "yanzhi.world.page")
      assert_eq(@sidecar.json_string(items[0], "type"), "iframe")
      assert_eq(@sidecar.json_string(items[0], "path"), "ui/world.html")
      assert_true(@sidecar.json_bool(items[0], "postMessage"))
    }
    _ => fail("world manifest 缺少 consolePages 元数据")
  }
}
