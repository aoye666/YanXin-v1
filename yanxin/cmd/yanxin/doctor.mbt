///|
/// `yanxin doctor` 的补充检查：IPC socket 与配置里的子进程。
///
/// 两条原则：
///   - 没配 IPC / 没配 services 是正常部署，不报失败；
///   - 拿不到可靠信息就如实输出 null / unavailable，不编造 running 状态。

///|
/// /proc 里的目录名是否是数字 pid。
fn is_pid_name(name : String) -> Bool {
  if name == "" {
    return false
  }
  for ch in name {
    if ch < '0' || ch > '9' {
      return false
    }
  }
  true
}

///|
/// 扫描 `/proc/<pid>/cmdline`，返回 `(pid, argv)` 列表。
/// `/proc` 不可读时返回 `None`（例如非 Linux 环境），调用方据此报 unknown。
async fn proc_argv_list() -> Array[(Int32, Array[String])]? {
  let names = @fs.readdir("/proc") catch { _ => return None }
  let out : Array[(Int32, Array[String])] = []
  for name in names {
    if !is_pid_name(name) {
      continue
    }
    let pid = try {
      @string.parse_int(name)
    } catch {
      _ => -1
    }
    if pid <= 0 {
      continue
    }
    let data = @fs.read_file("/proc/" + name + "/cmdline") catch {
      _ => continue
    }
    let text = data.text() catch { _ => continue }
    let argv : Array[String] = []
    for part in text.split("\u{0}") {
      if !part.is_empty() {
        argv.push(part.to_owned())
      }
    }
    if argv.length() > 0 {
      out.push((pid, argv))
    }
  }
  Some(out)
}

///|
/// 取路径最后一段（cmd 可能是绝对路径，argv[0] 可能只是基名）。
fn last_path_component(path : String) -> String {
  let mut last = path
  for part in path.split("/") {
    if !part.is_empty() {
      last = part.to_owned()
    }
  }
  last
}

///|
/// 一个 `/proc` 进程的 argv 是否对应配置里的服务：
/// argv[0] 的基名等于 cmd 的基名，且后面的参数逐个相等。
fn service_argv_matches(
  spec : @process.ServiceSpec,
  argv : Array[String],
) -> Bool {
  if argv.length() != spec.args.length() + 1 {
    return false
  }
  if last_path_component(argv[0]) != last_path_component(spec.cmd) {
    return false
  }
  let mut i = 0
  while i < spec.args.length() {
    if argv[i + 1] != spec.args[i] {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// 查找服务二进制：cmd 带 `/` 时当路径，否则按 PATH 逐个目录找。
/// 返回 `(是否可执行, 解析到的路径)`。
async fn find_executable(cmd : String) -> (Bool, String) {
  if cmd == "" {
    return (false, "")
  }
  if cmd.contains("/") {
    let ok = @fs.can_execute(cmd)
    return (ok, if ok { cmd } else { "" })
  }
  let path_var = match @env.get_env_var("PATH") {
    Some(value) => value
    None => "/usr/local/bin:/usr/bin:/bin"
  }
  for part in path_var.split(":").collect() {
    let dir = part.to_owned()
    if dir == "" {
      continue
    }
    let candidate = dir + "/" + cmd
    if @fs.can_execute(candidate) {
      return (true, candidate)
    }
  }
  (false, "")
}

///|
/// 子进程检查结果（JSON）：
/// `{configured, ok, items:[{name, cmd, args, binary_found, binary_path,
/// running, pids, running_source}]}`。
///
/// `running` 只在 /proc 可读时给布尔值（pid 列表也一并给出），否则为 null，
/// 避免把「判断不了」说成「没在跑」。
async fn services_report(specs : Array[@process.ServiceSpec]) -> Json {
  let proc_list = proc_argv_list()
  let items : Array[Json] = []
  let mut binaries_ok = true
  for spec in specs {
    let (found, resolved) = find_executable(spec.cmd)
    if !found {
      binaries_ok = false
    }
    let args_json : Array[Json] = []
    for arg in spec.args {
      args_json.push(Json::string(arg))
    }
    let pids_json : Array[Json] = []
    let mut running = Json::null()
    let mut running_source = "unavailable"
    match proc_list {
      Some(procs) => {
        running_source = "proc"
        for entry in procs {
          let (pid, argv) = entry
          if service_argv_matches(spec, argv) {
            pids_json.push(Json::number(pid.to_double()))
          }
        }
        running = Json::boolean(pids_json.length() > 0)
      }
      None => ()
    }
    items.push(
      Json::object({
        "name": Json::string(spec.name),
        "cmd": Json::string(spec.cmd),
        "args": Json::array(args_json),
        "binary_found": Json::boolean(found),
        "binary_path": Json::string(resolved),
        "running": running,
        "pids": Json::array(pids_json),
        "running_source": Json::string(running_source),
      }),
    )
  }
  Json::object({
    "configured": Json::number(specs.length().to_double()),
    "ok": Json::boolean(binaries_ok),
    "items": Json::array(items),
  })
}

///|
/// IPC socket 检查结果（JSON）：
/// `{run_dir, ok, sockets:[{path, ok}]}`。
///
/// 没有 `*.sock` 时 `sockets` 为空、`ok` 为 true —— 未配置 IPC 服务的部署
/// 是正常形态。连接失败的 socket 视为陈旧（stale），只报告不阻断 doctor。
async fn ipc_socket_report(run_dir : String) -> Json {
  let sockets : Array[Json] = []
  let names = @fs.readdir(run_dir) catch { _ => [] }
  let mut all_ok = true
  for name in names {
    if !name.has_suffix(".sock") {
      continue
    }
    let path = @platform.join([run_dir, name])
    let connected = try {
      let conn = @ipc.UdsConn::connect(path)
      conn.close()
      true
    } catch {
      _ => false
    }
    if !connected {
      all_ok = false
    }
    sockets.push(
      Json::object({
        "path": Json::string(path),
        "ok": Json::boolean(connected),
      }),
    )
  }
  Json::object({
    "run_dir": Json::string(run_dir),
    "ok": Json::boolean(all_ok),
    "sockets": Json::array(sockets),
  })
}
