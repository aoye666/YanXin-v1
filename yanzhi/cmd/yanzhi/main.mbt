///|
fn print_help() -> Unit {
  println("yanzhi 0.1.0 — 研志官方 Agent 安装器")
  println("")
  println("Usage: yanzhi <command> [options]")
  println("")
  println("Commands:")
  println("  install   安装研志到研心数据目录（--data-dir / --yanxin-version / --force / --dry-run）")
  println("  verify    验收安装产物")
  println("  version   输出版本信息")
  println("  --help    显示帮助")
}

///|
fn arg_value(args : Array[String], name : String) -> String? {
  let mut i = 2
  while i < args.length() {
    if args[i] == name && i + 1 < args.length() {
      return Some(args[i + 1])
    }
    i = i + 1
  }
  None
}

///|
fn has_flag(args : Array[String], name : String) -> Bool {
  let mut i = 2
  while i < args.length() {
    if args[i] == name {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn data_dir(args : Array[String]) -> String {
  match arg_value(args, "--data-dir") {
    Some(value) => value
    None => {
      println("需要 --data-dir <研心数据目录>")
      @env.exit(2)
    }
  }
}

///|
/// 要校验的研心版本：`--yanxin-version` > `YANXIN_VERSION` 环境变量 > 0.1.0。
///
/// 包清单的 `requires.yanxin` 拿它来比较；不再把版本写死在校验调用里。
fn yanxin_version(args : Array[String]) -> String {
  match arg_value(args, "--yanxin-version") {
    Some(value) => value
    None =>
      match @env.get_env_var("YANXIN_VERSION") {
        Some(value) => if value == "" { "0.1.0" } else { value }
        None => "0.1.0"
      }
  }
}

///|
async fn command_install(args : Array[String]) -> Unit {
  let target = data_dir(args)
  let manifest = @agent.builtin_manifest()
  @agent.validate_manifest(manifest, yanxin_version(args)) catch {
    @agent.PackageError(message~) => {
      println("清单校验失败：" + message)
      @env.exit(1)
    }
    _ => {
      println("清单校验失败")
      @env.exit(1)
    }
  }
  let report = @agent.install(
    manifest,
    target,
    force=has_flag(args, "--force"),
    dry_run=has_flag(args, "--dry-run"),
  ) catch {
    @agent.PackageError(message~) => {
      println("安装失败：" + message)
      @env.exit(1)
    }
    _ => {
      println("安装失败")
      @env.exit(1)
    }
  }
  println(report.to_json().stringify())
}

///|
async fn command_verify(args : Array[String]) -> Unit {
  let target = data_dir(args)
  let results = @agent.verify(target) catch { _ => [] }
  let items : Array[Json] = []
  for item in results {
    items.push(item.to_json())
  }
  let ok = @agent.verify_ok(results)
  println(
    Json::object({ "ok": Json::boolean(ok), "checks": Json::array(items) }).stringify(),
  )
  if !ok {
    @env.exit(1)
  }
}

///|
fn command_version(args : Array[String]) -> Unit {
  let manifest = @agent.builtin_manifest()
  if has_flag(args, "--json") {
    let plugins : Array[Json] = []
    for plugin in manifest.plugins {
      plugins.push(Json::string(plugin.id))
    }
    println(
      Json::object({
        "id": Json::string(manifest.id),
        "name": Json::string(manifest.name),
        "version": Json::string(manifest.version),
        "requires_yanxin": Json::string(manifest.requires_yanxin),
        "modes": Json::array(
          manifest.modes.map(fn(item) { Json::string(item) }),
        ),
        "plugins": Json::array(plugins),
      }).stringify(),
    )
  } else {
    println(
      "研志 \{manifest.version}（需要研心 \{manifest.requires_yanxin}）",
    )
  }
}

///|
async fn main {
  let args = @env.args()
  let cmd = if args.length() > 1 { args[1] } else { "" }
  match cmd {
    "" | "--help" | "-h" => print_help()
    "install" => command_install(args)
    "verify" => command_verify(args)
    "version" => command_version(args)
    _ => {
      println("unknown command: " + cmd)
      print_help()
      @env.exit(2)
    }
  }
}
