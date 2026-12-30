///|
/// 一项验收结果。
pub struct CheckResult {
  ok : Bool
  name : String
  detail : String
}

///|
pub fn CheckResult::to_json(self : CheckResult) -> Json {
  Json::object({
    "ok": Json::boolean(self.ok),
    "name": Json::string(self.name),
    "detail": Json::string(self.detail),
  })
}

///|
fn check(ok : Bool, name : String, detail : String) -> CheckResult {
  { ok, name, detail, }
}

///|
async fn fs_exists(path : String) -> Bool {
  @fs.exists(path) catch {
    _ => false
  }
}

///|
/// 验收安装产物；返回所有检查项（`ok` 全为 true 表示通过）。
pub async fn verify(data_dir : String) -> Array[CheckResult] {
  let results : Array[CheckResult] = []
  let root = agent_dir(data_dir)
  let root_ok = fs_exists(root)
  results.push(
    check(root_ok, "agent_dir", if root_ok { root } else { "缺少 " + root }),
  )
  for name in ["AGENTS.md", "SOUL.md", "USER.md"] {
    let path = persona_path(root, name)
    let found = fs_exists(path)
    results.push(
      check(
        found,
        "persona:" + name,
        if found {
          "ok"
        } else {
          "缺少 " + path
        },
      ),
    )
  }
  let boot_exists = fs_exists(boot_path(root))
  let initialized = is_initialized(root)
  results.push(
    check(
      boot_exists || initialized,
      "boot_state",
      if initialized {
        "已初始化（boot.md 已销毁）"
      } else if boot_exists {
        "待初始化（boot.md 存在）"
      } else {
        "boot.md 缺失且未初始化"
      },
    ),
  )
  let world_path = root + "/world.yml"
  let (world_ok, world_detail) = if fs_exists(world_path) {
    let data = @fs.read_file(world_path) catch { _ => @utf8.encode("") }
    let text = data.text() catch { _ => "" }
    let parsed = @json.parse(text) catch { _ => Json::null() }
    let valid = try {
      let _ = @world.parse_world(parsed) catch { e => raise e }
      true
    } catch {
      _ => false
    }
    if valid {
      (true, "可被 world 插件解析")
    } else {
      (false, "不是合法的世界定义（world 插件解析失败）")
    }
  } else {
    (false, "缺失 " + world_path)
  }
  results.push(check(world_ok, "world_yml", world_detail))
  let manifest = builtin_manifest()
  for plugin in manifest.plugins {
    let plugin_dir = data_dir + "/" + plugin.path
    let marker = plugin_dir + "/manifest.json"
    let (found_ok, detail) = if fs_exists(marker) {
      let data = @fs.read_file(marker) catch { _ => @utf8.encode("") }
      let text = data.text() catch { _ => "" }
      let outcome = try {
        Ok(@plugin-system.parse_manifest(text, plugin_dir))
      } catch {
        @plugin-system.ManifestError::ManifestError(message~) => Err(message)
        _ => Err("manifest 校验失败")
      }
      match outcome {
        Ok(parsed) =>
          if parsed.id() == plugin.id {
            (true, "ok")
          } else {
            (false, "manifest id 不匹配：期望 \{plugin.id}，实际 \{parsed.id()}")
          }
        Err(message) => (false, "manifest 不合法：" + message)
      }
    } else {
      (false, "缺少 " + marker)
    }
    results.push(check(found_ok, "plugin:" + plugin.id, detail))
  }
  // Y2 / Y9：控制台页面与世界页 iframe 文件、预设整合包清单
  let preset_pages_dir = data_dir + "/plugins/yanzhi.preset/console_pages"
  let pages = @preset.console_pages()
  let mut pages_ok = pages.length() > 0
  for pair in pages {
    if !fs_exists(preset_pages_dir + "/" + pair.0) {
      pages_ok = false
    }
  }
  results.push(
    check(
      pages_ok,
      "console_pages",
      if pages_ok {
        "预设控制台页面齐全（\{pages.length()} 个文件）"
      } else {
        "缺少 " + preset_pages_dir + " 下的控制台页面"
      },
    ),
  )
  let world_page = data_dir + "/plugins/yanzhi.world/ui/world.html"
  let world_page_ok = fs_exists(world_page)
  results.push(
    check(
      world_page_ok,
      "world_page",
      if world_page_ok {
        "世界页 iframe 就绪"
      } else {
        "缺少 " + world_page
      },
    ),
  )
  let bundle_path = data_dir + "/plugins/yanzhi.preset/bundle.json"
  let (bundle_ok, bundle_detail) = if fs_exists(bundle_path) {
    let data = @fs.read_file(bundle_path) catch { _ => @utf8.encode("") }
    let text = data.text() catch { _ => "" }
    let bundle = @json.parse(text) catch { _ => Json::null() }
    let modes = @preset.preset_modes()
    let plugins = @preset.official_plugins()
    let mut ok = true
    for mode in modes {
      if !@sidecar.json_string_array(bundle, "modes").contains(mode) {
        ok = false
      }
    }
    for plugin in plugins {
      if !@sidecar.json_string_array(bundle, "plugins").contains(plugin) {
        ok = false
      }
    }
    let console_pages = @sidecar.json_string_array(bundle, "consolePageFiles")
    for pair in pages {
      if !console_pages.contains(pair.0) {
        ok = false
      }
    }
    if ok {
      (true, "四模式 + 五组插件 + 世界模板 + 渠道适配器 + 控制台页面齐全")
    } else {
      (false, "整合包清单不完整")
    }
  } else {
    (false, "缺少 " + bundle_path)
  }
  results.push(check(bundle_ok, "preset_bundle", bundle_detail))
  let modes = @agent-engine.builtin_modes()
  let names = modes.map(fn(mode) { mode.kind().to_string() })
  let mut modes_ok = true
  for expected in ["companion", "work", "group", "world"] {
    if !names.contains(expected) {
      modes_ok = false
    }
  }
  results.push(
    check(
      modes_ok,
      "modes",
      if modes_ok {
        "四模式齐全"
      } else {
        "缺少内置模式"
      },
    ),
  )
  results
}

///|
/// 验收是否全部通过。
pub fn verify_ok(results : Array[CheckResult]) -> Bool {
  for item in results {
    if !item.ok {
      return false
    }
  }
  true
}
