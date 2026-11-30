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
async fn command_console(args : Array[String]) -> Unit {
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
  @storage.migrate(db, [@web-console.console_migration()]) catch {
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
  // 首次启动：自动生成管理员账号，密码打印到控制台（只此一次）。
  let admin_count = db.query_int("SELECT COUNT(*) FROM admin_users") catch {
    _ => None
  }
  match admin_count {
    Some(0L) => {
      let password = @web-console.make_salt("admin")
      app.auth.set_admin("admin", password) catch {
        _ => ()
      }
      println("initial admin: admin / \{password}")
    }
    _ => ()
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
