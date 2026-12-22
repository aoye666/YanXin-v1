///|
/// 是否带某个布尔参数。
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
/// `yanxin version [--json]`
async fn command_version(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  if has_flag(args, "--json") {
    println(
      Json::object({
        "version": Json::string("0.1.0"),
        "git_sha": Json::string("dev"),
        "channel": Json::string("stable"),
        "data_dir": Json::string(dirs.root),
      }).stringify(),
    )
  } else {
    println("yanxin 0.1.0 (dev, stable)")
    println("data_dir: \{dirs.root}")
  }
}

///|
/// `yanxin console [--data-dir <dir>] [--port <port>]`
///
/// 启动 web-console 的 HTTP 服务（仅监听 127.0.0.1）。
///
/// `--help` / `-h` 只打印用法后退出 0，**不启动服务**：
/// 之前没有这个分支，`yanxin console --help` 会真的去监听端口，
/// 在脚本里探测帮助文本时会把 8787 占住，看起来像"卡死"。
async fn command_console(args : Array[String]) -> Unit {
  if has_flag(args, "--help") || has_flag(args, "-h") {
    println("用法: yanxin console [--data-dir <dir>] [--port <port>]")
    println("")
    println("  --data-dir <dir>  数据目录（默认 ~/.yanxin）")
    println(
      "  --port <port>     监听端口（默认 8787，仅绑定 127.0.0.1）",
    )
    return
  }
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  @platform.ensure_layout(dirs) catch {
    error => {
      println("初始化失败：\{error}")
      @env.exit(1)
    }
  }
  let db = @storage.Db::open(dirs.db_file) catch {
    error => {
      match error {
        @storage.SqliteError::SqliteError(message~) =>
          println("打开数据库失败：" + message)
        _ => println("打开数据库失败")
      }
      @env.exit(1)
    }
  }
  // 控制台要读写的表分布在三个模块里：
  //   - console_migration   → admin_users / auth_sessions / ui_prefs
  //   - agent_engine_migration → agents / sessions / messages / tasks …
  //   - channel_migration   → channel_accounts / identities / group_members
  // 只跑 console_migration 时，向导「创建 Agent」会因 agents 表不存在而失败。
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
    @agent-engine.agent_engine_reasoning_migration(),
    @channel-gateway.channel_migration(),
    @scheduler.scheduler_migration(),
    @plugin-system.plugin_system_migration(),
    @memory.memory_migration(),
    @llm-gateway.usage_migration(),
  ]) catch {
    error => {
      match error {
        @storage.SqliteError::SqliteError(message~) =>
          println("控制台迁移失败：" + message)
        _ => println("控制台迁移失败")
      }
      db.close()
      @env.exit(1)
    }
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dirs.root)
  // 首次启动**不再自动生成管理员**：没有管理员时，控制台会把所有人带到
  // /wizard，由用户在浏览器里自己设密码（这才是初始化该有的样子）。
  //
  // 终端里没法开浏览器时留个后门：`--admin-password <pw>` 直接预置管理员。
  let admin_count = db.query_int("SELECT COUNT(*) FROM admin_users") catch {
    _ => None
  }
  let preset = arg_value(args, "--admin-password")
  match preset {
    Some(password) => {
      app.auth.set_admin("admin", password) catch {
        _ => ()
      }
      println("已按 --admin-password 预置管理员：admin")
    }
    None => ()
  }
  let recount = db.query_int("SELECT COUNT(*) FROM admin_users") catch {
    _ => None
  }
  let still_missing = match recount {
    Some(count) => count == 0L
    None => true
  }
  match still_missing {
    true =>
      println(
        "首次启动：管理员未设置，打开控制台后会自动进入初始化向导（/wizard）",
      )
    false => println("管理员已就绪")
  }
  let port = match arg_value(args, "--port") {
    Some(value) => @string.parse_int(value) catch { _ => 8787 }
    None => 8787
  }
  println("console listening: http://127.0.0.1:\{port}")
  @web-console.serve(app, @socket.Addr::new(0x7F000001, port))
}

///|
/// `yanxin migrate --from <旧目录> --to <新数据目录> [--dry-run]`
///
/// 第一版迁移：把旧研心的人格文件（AGENTS.md / SOUL.md / USER.md /
/// identity.yml / config.yml）复制到新数据目录的 `agents/migrated/`。
/// 记忆 / 统计 / 会话的完整迁移留待后续（见 spec）。
async fn command_migrate(args : Array[String]) -> Unit {
  let from = match arg_value(args, "--from") {
    Some(value) => value
    None => {
      println("migrate 需要 --from <旧研心目录>")
      @env.exit(2)
    }
  }
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let to = match arg_value(args, "--to") {
    Some(value) => value
    None => dirs.root
  }
  if !@fs.exists(from) {
    println("旧目录不存在：\{from}")
    @env.exit(1)
  }
  let known = ["AGENTS.md", "SOUL.md", "USER.md", "identity.yml", "config.yml"]
  let found : Array[Json] = []
  for name in known {
    if @fs.exists(from + "/" + name) {
      found.push(Json::string(name))
    }
  }
  let dry_run = has_flag(args, "--dry-run")
  let report = Json::object({
    "from": Json::string(from),
    "to": Json::string(to),
    "dry_run": Json::boolean(dry_run),
    "found": Json::array(found),
  })
  println(report.stringify())
  if dry_run {
    return
  }
  let agent_dir = to + "/agents/migrated"
  @fs.mkdir(agent_dir, recursive=true, allow_exist=true) catch {
    error => {
      println("创建迁移目录失败：\{error}")
      @env.exit(1)
    }
  }
  for name in known {
    let source = from + "/" + name
    if @fs.exists(source) {
      let data = @fs.read_file(source) catch {
        error => {
          println("读取失败 \{source}：\{error}")
          continue
        }
      }
      @fs.write_file(agent_dir + "/" + name, data) catch {
        error => println("写入失败 \{name}：\{error}")
      }
    }
  }
  println("迁移完成：\{agent_dir}")
}
