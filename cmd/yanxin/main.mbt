///|
fn print_help() -> Unit {
  println("yanxin 0.1.0")
  println("")
  println("Usage: yanxin <command> [options]")
  println("")
  println("Commands:")
  println("  init      初始化数据目录")
  println("  doctor    环境自检")
  println("  serve     启动服务（supervisor）")
  println("  gateway   启动本地 AI 网关（OpenAI 兼容）")
  println("  backup    备份数据")
  println("  restore   恢复数据")
  println("  --help    显示帮助")
  println("  --version 显示版本")
}

///|
fn data_dir_from_args(args : Array[String]) -> String {
  let mut i = 2
  while i < args.length() {
    if args[i] == "--data-dir" && i + 1 < args.length() {
      return args[i + 1]
    }
    i = i + 1
  }
  @platform.default_data_dir()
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
async fn command_init(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  @platform.ensure_layout(dirs) catch {
    error => {
      println("初始化失败：\{error}")
      @env.exit(1)
    }
  }
  let config_exists = @fs.exists(dirs.config_file)
  if !config_exists {
    @fs.write_file(
      dirs.config_file,
      @utf8.encode("log_level: info\n"),
      append=false,
      create_mode=@fs.CreateMode::CreateNew,
      permission=384,
    ) catch {
      error => {
        println("写入默认配置失败：\{error}")
        @env.exit(1)
      }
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
  @storage.migrate(db, []) catch {
    error => {
      match error {
        @storage.SqliteError::SqliteError(message~) =>
          println("数据库迁移失败：" + message)
        _ => println("数据库迁移失败")
      }
      db.close()
      @env.exit(1)
    }
  }
  db.close()
  println("初始化完成：\{dirs.root}")
}

///|
async fn command_doctor(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let missing = @platform.check_layout(dirs) catch { _ => [dirs.root] }
  let mut db_version = 0
  let mut db_ok = false
  if @fs.exists(dirs.db_file) {
    let db = @storage.Db::open(dirs.db_file) catch {
      _ => {
        println(
          Json::object({
            "ok": Json::boolean(false),
            "data_dir": Json::string(dirs.root),
            "error": Json::string("数据库无法打开"),
          }).stringify(),
        )
        @env.exit(1)
      }
    }
    db_version = @storage.current_version(db) catch { _ => 0 }
    db.close()
    db_ok = true
  }
  let missing_json : Array[Json] = []
  for path in missing {
    missing_json.push(Json::string(path))
  }
  println(
    Json::object({
      "ok": Json::boolean(missing_json.length() == 0),
      "data_dir": Json::string(dirs.root),
      "config": Json::boolean(@fs.exists(dirs.config_file)),
      "db": Json::boolean(db_ok),
      "db_version": Json::number(db_version.to_double()),
      "missing": Json::array(missing_json),
    }).stringify(),
  )
  if missing_json.length() > 0 {
    @env.exit(1)
  }
}

///|
/// 启动主进程：初始化数据目录、加载服务、进入 supervisor 循环。
/// SIGINT / SIGTERM 触发全局取消，supervisor 的 task group 随之退出。
async fn command_serve(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  @platform.ensure_layout(dirs) catch {
    error => {
      println("初始化失败：\{error}")
      @env.exit(1)
    }
  }
  let services = load_services(dirs.config_file) catch {
    error => {
      println("读取服务配置失败：\{error}")
      @env.exit(1)
    }
  }
  println(
    Json::object({
      "event": Json::string("serve_start"),
      "data_dir": Json::string(dirs.root),
      "services": Json::number(services.length().to_double()),
    }).stringify(),
  )
  @signal.set_global_cancellation_signals([
    @signal.Signal::SIGINT,
    @signal.Signal::SIGTERM,
  ])
  // 取消是协作式的：`catch` 捕获不到它，清理必须放 `defer`。
  defer println(
    Json::object({ "event": Json::string("serve_stop") }).stringify(),
  )
  let supervisor = @process.Supervisor::new(services)
  supervisor.run()
}

///|
async fn command_backup(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let out = match arg_value(args, "--out") {
    Some(path) => path
    None => dirs.backups_dir + "/backup-" + @env.now().to_string()
  }
  let info = @storage.backup_data_dir(dirs.root, out) catch {
    error => {
      println("备份失败：\{error}")
      @env.exit(1)
    }
  }
  println("备份完成：\{info.backup_dir}")
}

///|
async fn command_restore(args : Array[String]) -> Unit {
  let target = data_dir_from_args(args)
  let from = match arg_value(args, "--from") {
    Some(path) => path
    None => {
      println("restore 需要 --from <备份目录>")
      @env.exit(2)
    }
  }
  @storage.restore_data_dir(from, target) catch {
    error => {
      println("恢复失败：\{error}")
      @env.exit(1)
    }
  }
  println("恢复完成：\{target}")
}

///|
async fn main {
  let args = @env.args()
  let cmd = if args.length() > 1 { args[1] } else { "" }
  match cmd {
    "" | "--help" | "-h" => print_help()
    "--version" | "-v" => println("yanxin 0.1.0")
    "init" => command_init(args)
    "doctor" => command_doctor(args)
    "serve" => command_serve(args)
    "gateway" => command_gateway(args)
    "backup" => command_backup(args)
    "restore" => command_restore(args)
    _ => {
      println("unknown command: " + cmd)
      print_help()
      @env.exit(2)
    }
  }
}
