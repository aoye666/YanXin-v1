///|
async fn print_help() -> Unit {
  let info = current_version_info()
  println("yanxin " + version_summary(info))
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
  println("  console   启动 Web 控制台（127.0.0.1）")
  println("  migrate   旧研心数据迁移（--from/--to/--dry-run）")
  println(
    "  channel   渠道账号（QQ 官方机器人接入 / 列表 / 停用）",
  )
  println("  version   输出版本信息（--json）或检查更新（--check）")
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
      append_cli_audit(dirs.root, "init", args, false, detail="初始化数据目录失败：\{error}")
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
        append_cli_audit(dirs.root, "init", args, false, detail="写入默认配置失败：\{error}")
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
      append_cli_audit(dirs.root, "init", args, false, detail="打开数据库失败")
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
      append_cli_audit(dirs.root, "init", args, false, detail="数据库迁移失败")
      @env.exit(1)
    }
  }
  db.close()
  println("初始化完成：\{dirs.root}")
  append_cli_audit(dirs.root, "init", args, true, detail=dirs.root)
}

///|
async fn command_doctor(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let missing = @platform.check_layout(dirs) catch { _ => [dirs.root] }
  let mut db_version = 0
  let mut db_ok = false
  let mut db_writable = false
  if @fs.exists(dirs.db_file) {
    let db = @storage.Db::open(dirs.db_file) catch {
      _ => {
        append_cli_audit(
          dirs.root, "doctor", args, false, detail="数据库无法打开",
        )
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
    db.exec("CREATE TABLE IF NOT EXISTS _yanxin_doctor_check (id INTEGER)") catch {
      _ => ()
    }
    let writable = try {
      db.exec("INSERT INTO _yanxin_doctor_check (id) VALUES (1)")
      true
    } catch {
      _ => false
    }
    db_writable = writable
    db.close()
    db_ok = true
  }
  // 控制台端口占用检查（默认 8787，可被 --port 覆盖但 doctor 只报默认）。
  //
  // 这里也开 `reuse_addr`：真起服务时用的就是 REUSEADDR，所以只有同样带
  // 该选项的探测才能准确回答「我能不能绑上去」。开着 REUSEADDR bind 仍然
  // 会被**正在监听**的进程挡住，只是忽略 TIME_WAIT 残留。
  let console_port_status = try {
    let listener = @socket.TcpServer(
      @socket.Addr::new(0x7F000001, 8787),
      reuse_addr=true,
    )
    listener.close()
    "free"
  } catch {
    _ => "busy"
  }
  let missing_json : Array[Json] = []
  for path in missing {
    missing_json.push(Json::string(path))
  }
  // 磁盘余量：数据目录还没初始化时向上找存在的祖先目录。取不到就报 null，
  // 不把「不知道」当成「够用」也不当成失败。
  let disk = disk_space_for_dir(dirs.root)
  let disk_free_json = match disk {
    Some((free, _)) => Json::number(free.to_double())
    None => Json::null()
  }
  let disk_total_json = match disk {
    Some((_, total)) => Json::number(total.to_double())
    None => Json::null()
  }
  let disk_ok = match disk {
    Some((free, _)) => free >= min_disk_free_bytes
    None => true
  }
  // IPC socket：列出 run/ 下的 *.sock 并实际连一下；空列表视为正常。
  let ipc_json = ipc_socket_report(dirs.run_dir)
  // 子进程：配置里的 services 逐项检查 cmd 可执行；/proc 可读时再报是否在跑。
  let services = load_services(dirs.config_file)
  let services_json = services_report(services)
  let doctor_ok = missing_json.length() == 0 && disk_ok
  println(
    Json::object({
      "ok": Json::boolean(doctor_ok),
      "data_dir": Json::string(dirs.root),
      "config": Json::boolean(@fs.exists(dirs.config_file)),
      "db": Json::boolean(db_ok),
      "db_version": Json::number(db_version.to_double()),
      "db_writable": Json::boolean(db_writable),
      "console_port": Json::string(console_port_status),
      "disk_free_bytes": disk_free_json,
      "disk_total_bytes": disk_total_json,
      "disk_min_free_bytes": Json::number(min_disk_free_bytes.to_double()),
      "disk_ok": Json::boolean(disk_ok),
      "ipc": ipc_json,
      "services": services_json,
      "missing": Json::array(missing_json),
    }).stringify(),
  )
  append_cli_audit(
    dirs.root,
    "doctor",
    args,
    doctor_ok,
    detail="missing=" + missing_json.length().to_string(),
  )
  if missing_json.length() > 0 || !disk_ok {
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
  let services = load_services(dirs.config_file, data_dir=dirs.root) catch {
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
  let sink = @log.FileSink::new(dirs.logs_dir, "serve")
  let logger = @log.Logger::new("yanxin", sink=@log.File(sink))
  let supervisor = @process.Supervisor::new(services, logger=Some(logger))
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
      append_cli_audit(
        dirs.root, "backup", args, false, detail="备份失败：\{error}",
      )
      @env.exit(1)
    }
  }
  println("备份完成：\{info.backup_dir}")
  append_cli_audit(
    dirs.root, "backup", args, true, detail=info.backup_dir,
  )
}

///|
async fn command_restore(args : Array[String]) -> Unit {
  let target = data_dir_from_args(args)
  let from = match arg_value(args, "--from") {
    Some(path) => path
    None => {
      println("restore 需要 --from <备份目录>")
      append_cli_audit(target, "restore", args, false, detail="缺少 --from")
      @env.exit(2)
    }
  }
  @storage.restore_data_dir(from, target) catch {
    error => {
      println("恢复失败：\{error}")
      append_cli_audit(
        target, "restore", args, false, detail="恢复失败：\{error}",
      )
      @env.exit(1)
    }
  }
  println("恢复完成：\{target}")
  append_cli_audit(target, "restore", args, true, detail=target)
}

///|
async fn main {
  let args = @env.args()
  let cmd = if args.length() > 1 { args[1] } else { "" }
  match cmd {
    "" | "--help" | "-h" => print_help()
    "--version" | "-v" =>
      println("yanxin " + version_summary(current_version_info()))
    "init" => command_init(args)
    "doctor" => command_doctor(args)
    "serve" => command_serve(args)
    "gateway" => command_gateway(args)
    "backup" => command_backup(args)
    "restore" => command_restore(args)
    "version" => command_version(args)
    "console" => command_console(args)
    "migrate" => command_migrate(args)
    "channel" => command_channel(args)
    _ => {
      println("unknown command: " + cmd)
      print_help()
      @env.exit(2)
    }
  }
}
