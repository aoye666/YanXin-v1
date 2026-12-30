///|
test "preset：manifest 与人格骨架" {
  let manifest = @preset.build_manifest()
  assert_true(manifest.stringify().contains("yanzhi.preset"))
  assert_true(manifest.stringify().contains("apiVersion"))
  let files = @preset.persona_skeleton()
  assert_eq(files.length(), 4)
  let mut found_boot = false
  for pair in files {
    if pair.0 == "boot.md" {
      found_boot = true
    }
    // 骨架里不能出现具体人格内容
    assert_false(pair.1.contains("小研会"))
  }
  assert_true(found_boot)
  assert_true(@preset.should_destroy_boot(true))
  assert_false(@preset.should_destroy_boot(false))
}

///|
test "preset：Y2 控制台页面元数据与 iframe 资源" {
  let manifest = @preset.build_manifest()
  let pages = @sidecar.json_field(manifest, "consolePages")
  match pages {
    Array(items) => {
      assert_eq(items.length(), 2)
      let mut found_world = false
      for item in items {
        assert_eq(@sidecar.json_string(item, "type"), "iframe")
        assert_true(@sidecar.json_bool(item, "postMessage"))
        assert_true(@sidecar.json_string(item, "path") != "")
        if @sidecar.json_string(item, "id") == "yanzhi.world.page" {
          found_world = true
          assert_eq(@sidecar.json_string(item, "path"), "ui/world.html")
        }
      }
      assert_true(found_world)
    }
    _ => fail("preset manifest 缺少 consolePages")
  }
  // 页面资源齐备，且是世界页 iframe + postMessage 骨架
  let files = @preset.console_pages()
  assert_eq(files.length(), 5)
  let mut world_html = ""
  let mut world_js = ""
  for pair in files {
    if pair.0 == "world.html" {
      world_html = pair.1
    }
    if pair.0 == "world.js" {
      world_js = pair.1
    }
  }
  assert_true(world_html.contains("data-plugin=\"yanzhi.world\""))
  assert_true(world_html.contains("<script src=\"./world.js\">"))
  assert_true(world_js.contains("postMessage"))
  assert_true(world_js.contains("yanzhi:world.data"))
  assert_true(world_js.contains("yanzhi:world.action"))
}

///|
test "preset：Y9 整合打包四模式 + 五组插件 + 默认世界模板 + 渠道适配器 + 控制台页面" {
  let bundle = @preset.build_bundle()
  assert_eq(@sidecar.json_string_array(bundle, "modes"), [
    "companion", "work", "group", "world",
  ])
  assert_eq(@sidecar.json_string_array(bundle, "plugins"), [
    "yanzhi.world",
    "yanzhi.companion",
    "yanzhi.group",
    "yanzhi.media",
    "yanzhi.preset",
  ])
  let world = @sidecar.json_field(bundle, "world")
  assert_eq(@sidecar.json_string(world, "template"), "default")
  assert_eq(@sidecar.json_int(world, "tickSeconds"), 60)
  assert_true(world.stringify().contains("小研的房间"))
  assert_true(world.stringify().contains("团子"))
  let channels = @sidecar.json_field(bundle, "channels")
  match @sidecar.json_field(channels, "adapters") {
    Array(items) => {
      assert_eq(items.length(), 3)
      assert_eq(@sidecar.json_string(items[0], "protocol"), "milky")
      assert_true(@sidecar.json_string(items[0], "key_ref") != "")
    }
    _ => fail("整合包缺少渠道适配器")
  }
  assert_true(@sidecar.json_string(channels, "seed").contains("channels:"))
  assert_eq(@sidecar.json_string_array(bundle, "consolePageFiles").length(), 5)
  // 不预置人格，也不写真实密钥
  assert_true(@sidecar.json_bool(
    @sidecar.json_field(bundle, "persona"),
    "skeletonOnly",
  ))
  assert_false(bundle.stringify().contains("token:"))
}
