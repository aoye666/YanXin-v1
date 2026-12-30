///|
/// 安装报告。
pub struct InstallReport {
  created : Array[String]
  skipped : Array[String]
  dry_run : Bool
}

///|
pub fn InstallReport::to_json(self : InstallReport) -> Json {
  let created : Array[Json] = []
  for item in self.created {
    created.push(Json::string(item))
  }
  let skipped : Array[Json] = []
  for item in self.skipped {
    skipped.push(Json::string(item))
  }
  Json::object({
    "ok": Json::boolean(true),
    "dry_run": Json::boolean(self.dry_run),
    "created": Json::array(created),
    "skipped": Json::array(skipped),
  })
}

///|
/// Agent 目录。
pub fn agent_dir(data_dir : String) -> String {
  data_dir + "/agents/yanzhi"
}

///|
/// 写一个文件；已存在且非 force 时记入 skipped。
async fn write_file_guarded(
  path : String,
  content : String,
  force : Bool,
  report : InstallReport,
) -> Unit raise PackageError {
  let exists = @fs.exists(path) catch { _ => false }
  if exists && !force {
    report.skipped.push(path)
    return
  }
  @fs.write_file(path, @utf8.encode(content)) catch {
    _ => ()
  }
  report.created.push(path)
}

///|
/// 安装研志包到数据目录。
///
/// - `force=false`：已存在的文件跳过
/// - `dry_run=true`：只做检查，不写文件
pub async fn install(
  manifest : PackageManifest,
  data_dir : String,
  force~ : Bool = false,
  dry_run~ : Bool = false,
) -> InstallReport raise PackageError {
  guard data_dir != "" else { raise package_error("data_dir 不能为空") }
  let report : InstallReport = { created: [], skipped: [], dry_run, }
  let root = agent_dir(data_dir)
  if dry_run {
    // 只记录将会写入的路径
    report.created.push(root + "/AGENTS.md")
    report.created.push(root + "/SOUL.md")
    report.created.push(root + "/USER.md")
    report.created.push(root + "/boot.md")
    report.created.push(root + "/world.yml")
    report.created.push(data_dir + "/config.yml")
    for plugin in manifest.plugins {
      report.created.push(data_dir + "/" + plugin.path)
    }
    for pair in @preset.console_pages() {
      report.created.push(
        data_dir + "/plugins/yanzhi.preset/console_pages/" + pair.0,
      )
    }
    report.created.push(data_dir + "/plugins/yanzhi.world/ui/world.html")
    report.created.push(data_dir + "/plugins/yanzhi.preset/bundle.json")
    return report
  }
  @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    _ => raise package_error("创建 Agent 目录失败：\{root}")
  }
  for pair in persona_files() {
    write_file_guarded(root + "/" + pair.0, pair.1, force, report)
  }
  // boot.md：只有既无 boot.md 也无完成标记时才写
  let boot_path = root + "/boot.md"
  let should_boot = should_write_boot(root) catch { _ => false }
  let boot_present = @fs.exists(boot_path) catch { _ => false }
  if should_boot {
    write_file_guarded(boot_path, boot_content(), force, report)
  } else if boot_present {
    report.skipped.push(boot_path)
  }
  // Z5：初始化已完成（三份人格 + 完成标记）时，销毁残留的 boot.md。
  let _ = finalize_boot(root) catch { _ => false }
  write_file_guarded(
    root + "/world.yml",
    world_template_json().stringify(),
    force,
    report,
  )
  // 插件目录 + enable 清单
  for plugin in manifest.plugins {
    let plugin_dir = data_dir + "/" + plugin.path
    @fs.mkdir(plugin_dir, recursive=true, allow_exist=true) catch {
      _ => ()
    }
    let marker = plugin_dir + "/manifest.json"
    let marker_content = stamp_manifest(
      plugin_manifest(plugin.id),
      plugin.enabled,
      manifest.id,
    )
    write_file_guarded(marker, marker_content.stringify(), force, report)
  }
  // Y2 / Y9：控制台页面（预设总览 + 世界页 iframe）与整合包清单。
  // 页面资源与 `preset/console_pages/` 目录一一对应；世界页路径与
  // `world` 插件 manifest 的 `consolePages` 元数据一致。
  let preset_pages_dir = data_dir + "/plugins/yanzhi.preset/console_pages"
  let world_ui_dir = data_dir + "/plugins/yanzhi.world/ui"
  @fs.mkdir(preset_pages_dir, recursive=true, allow_exist=true) catch {
    _ => ()
  }
  @fs.mkdir(world_ui_dir, recursive=true, allow_exist=true) catch {
    _ => ()
  }
  for pair in @preset.console_pages() {
    write_file_guarded(preset_pages_dir + "/" + pair.0, pair.1, force, report)
    if pair.0 == "world.html" || pair.0 == "world.js" || pair.0 == "console.css" {
      write_file_guarded(world_ui_dir + "/" + pair.0, pair.1, force, report)
    }
  }
  write_file_guarded(
    data_dir + "/plugins/yanzhi.preset/bundle.json",
    @preset.build_bundle().stringify(),
    force,
    report,
  )
  // config.yml：追加渠道骨架，不覆盖已有内容
  let config_path = data_dir + "/config.yml"
  let config_exists = @fs.exists(config_path) catch { _ => false }
  let existing_text = if config_exists {
    let data = @fs.read_file(config_path) catch { _ => @utf8.encode("") }
    data.text() catch {
      _ => ""
    }
  } else {
    ""
  }
  if existing_text.contains("channels:") {
    report.skipped.push(config_path)
  } else {
    let prefix = if existing_text == "" {
      ""
    } else if existing_text.has_suffix("\n") {
      "\n"
    } else {
      "\n\n"
    }
    @fs.write_file(
      config_path,
      @utf8.encode(existing_text + prefix + channel_seed_yaml()),
      append=false,
    ) catch {
      _ => ()
    }
    report.created.push(config_path)
  }
  // Agent 记录：写进研心数据库（`<data_dir>/data/yanxin.db` 的 `agents` 表）。
  // 只写 persona 文件不写库，控制台的 Agent 列表看不到研志。
  let data_db_dir = data_dir + "/data"
  @fs.mkdir(data_db_dir, recursive=true, allow_exist=true) catch {
    _ => raise package_error("创建数据目录失败：\{data_db_dir}")
  }
  let db_path = data_db_dir + "/yanxin.db"
  let db = @storage.Db::open(db_path) catch {
    _ => raise package_error("打开研心数据库失败：\{db_path}")
  }
  @storage.migrate(db, [
    @agent-engine.agent_engine_migration(),
    @agent-engine.agent_engine_reasoning_migration(),
  ]) catch {
    _ => {
      db.close()
      raise package_error("研心数据库迁移失败：\{db_path}")
    }
  }
  let _ = @agent-engine.Agent::create(
    db,
    data_dir,
    manifest.id,
    manifest.name,
  ) catch {
    @agent-engine.AgentError::AgentError(message~) => {
      db.close()
      raise package_error("写入 Agent 记录失败：" + message)
    }
    _ => {
      db.close()
      raise package_error("写入 Agent 记录失败")
    }
  }
  db.close()
  report
}
