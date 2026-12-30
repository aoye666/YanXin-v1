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
/// `yanxin version [--json] [--check] [--manifest <url|file>]`
///
/// 版本号读 `VERSION` 文件、git sha 读 `GIT_SHA` 或工作树的 `.git`
/// （见 `version_info.mbt`），不再硬编码。`--check` 读发布清单比较版本
/// （见 `update.mbt`），只提示不安装。
async fn command_version(args : Array[String]) -> Unit {
  if has_flag(args, "--check") {
    return command_version_check(args)
  }
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let info = current_version_info()
  if has_flag(args, "--json") {
    println(
      Json::object({
        "version": Json::string(info.version),
        "git_sha": Json::string(info.git_sha),
        "channel": Json::string(info.channel),
        "data_dir": Json::string(dirs.root),
        "version_source": Json::string(info.version_source),
        "git_sha_source": Json::string(info.git_sha_source),
      }).stringify(),
    )
  } else {
    println("yanxin " + version_summary(info))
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
    @plugin-system.plugin_storage_migration(),
    @plugin-system.plugin_config_schema_migration(),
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

