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
    write_file_guarded(
      marker,
      Json::object({
        "id": Json::string(plugin.id),
        "enabled": Json::boolean(plugin.enabled),
        "package": Json::string(manifest.id),
      }).stringify(),
      force,
      report,
    )
  }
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
  report
}
