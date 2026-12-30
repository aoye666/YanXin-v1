///|
/// 插件进程错误。
pub(all) suberror PluginProcessError {
  PluginProcessError(message~ : String)
  /// 权限门拒绝：manifest 没声明这次 RPC 需要的能力（`permission_denied`）。
  PermissionDenied(message~ : String)
}

///|
fn process_error(message : String) -> PluginProcessError {
  PluginProcessError::PluginProcessError(message~)
}

///|
/// 启动插件后等待其监听 socket 的最长时间（毫秒）。
const LISTEN_TIMEOUT_MS : Int32 = 5_000

///|
/// 轮询间隔（毫秒）。
const POLL_INTERVAL_MS : Int32 = 20

///|
/// 一个已启动的插件 sidecar。
///
/// 为什么用 UDS 而不是 stdio：
///   - 插件进程的 stdout/stderr 要留给日志（`host/log` 之外的自打印），
///     走 stdio 会污染 RPC 帧；
///   - `foundation/ipc` 的 `UdsServer` / `IpcClient` 已经验证过（UDS 可行性验证）；
///   - 插件是 server（bind）、核心是 client（connect），这样核心不持有监听 fd，
///     插件崩溃时 socket 文件自动失效，重连语义清晰。
pub struct PluginProcess {
  manifest : Manifest
  child : @proc.Process
  conn : PluginConnection
  socket_path : String
  /// 插件在 `plugin/init` 响应里声明的工具。
  mut tools : Array[PluginToolInfo]
}

///|
pub fn PluginProcess::manifest(self : PluginProcess) -> Manifest {
  self.manifest
}

///|
pub fn PluginProcess::socket_path(self : PluginProcess) -> String {
  self.socket_path
}

///|
/// 插件在 `plugin/init` 里声明的工具（没有声明就是空）。
pub fn PluginProcess::tools(self : PluginProcess) -> Array[PluginToolInfo] {
  self.tools
}

///|
/// 记下插件声明的工具（`boot_plugin` 在 `plugin/init` 之后调用）。
pub fn PluginProcess::set_tools(
  self : PluginProcess,
  tools : Array[PluginToolInfo],
) -> Unit {
  self.tools = tools
}

///|
/// 启动插件：spawn 进程 → 等 socket 文件出现 → 连接 → 返回可用的 `PluginProcess`。
///
/// `services` 非空时，这条连接同时承载插件 → 核心的 `host/*` 请求。
/// 失败路径都会 kill 子进程，避免泄漏。
pub async fn spawn_plugin(
  group : @async.TaskGroup[Unit],
  manifest : Manifest,
  data_dir : String,
  services~ : HostServices? = None,
) -> PluginProcess raise PluginProcessError {
  let run_dir = data_dir + "/run/plugins"
  @fs.mkdir(run_dir, recursive=true, allow_exist=true) catch {
    _ => raise process_error("创建插件运行目录失败：\{run_dir}")
  }
  let socket_path = run_dir + "/" + manifest.id() + ".sock"
  // 清理上次残留
  let _ = @fs.remove(socket_path) catch { _ => () }
  let entry = manifest.dir() + "/" + manifest.entry()
  let exists = @fs.exists(entry) catch { _ => false }
  guard exists else { raise process_error("插件入口不存在：\{entry}") }
  let child = @proc.spawn(group, entry, ["--ipc", socket_path]) catch {
    _ => raise process_error("启动插件进程失败：\{entry}")
  }
  // 等 socket 文件出现并连接成功：文件出现到 listen() 之间可能有一小段竞态，
  // 首次 connect 可能被拒（ECONNREFUSED），要重试到超时。
  let mut conn : PluginConnection? = None
  let mut waited : Int32 = 0
  while waited < LISTEN_TIMEOUT_MS {
    let ready = @fs.exists(socket_path) catch { _ => false }
    if ready {
      conn = Some(
        PluginConnection::connect(group, socket_path, manifest, services),
      ) catch {
        _ => None
      }
      if conn is Some(_) {
        break
      }
    }
    @async.sleep(POLL_INTERVAL_MS)
    waited = waited + POLL_INTERVAL_MS
  }
  let conn = match conn {
    Some(value) => value
    None => {
      @proc.Process::cancel(child)
      raise process_error(
        "插件未在 \{LISTEN_TIMEOUT_MS}ms 内监听或连接失败：\{socket_path}",
      )
    }
  }
  { manifest, child, conn, socket_path, tools: [], }
}

///|
/// 发一个 RPC 请求并返回 `result`。
///
/// **每次调用先过权限门**（`check_rpc_permission`）：manifest 没声明这次 RPC
/// 需要的能力就直接拒绝，根本不发出去。插件回 `error`、超时、连接断开都抛
/// `PluginProcessError`。
pub async fn PluginProcess::call(
  self : PluginProcess,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 10_000,
) -> Json raise PluginProcessError {
  check_rpc_permission(self.manifest, method_name) catch {
    PermissionError::PermissionError(message~) =>
      raise PluginProcessError::PermissionDenied(message~)
  }
  self.conn.request(method_name, params, timeout_ms~)
}

///|
/// 停止插件：发 `plugin/stop`（尽力）→ 关连接 → 等退出 → 清理 socket 文件。
pub async fn PluginProcess::stop(self : PluginProcess) -> Unit {
  // 走 `call` 而不是裸连接请求：`plugin/stop` 虽然不设门，但保持
  // 「所有核心 → 插件 RPC 都先过权限判定」这一条路径。
  let _ = self.call("plugin/stop", Json::null(), timeout_ms=2000) catch {
    _ => Json::null()
  }
  self.conn.close()
  @proc.Process::cancel(self.child)
  let _ = @fs.remove(self.socket_path) catch { _ => () }
}

///|
/// 连接是否已关闭（停止 / 崩溃 / 重载 drain 后为 true）。
pub fn PluginProcess::is_closed(self : PluginProcess) -> Bool {
  self.conn.is_closed()
}

///|
/// 非阻塞查询插件是否还活着。
pub fn PluginProcess::is_running(self : PluginProcess) -> Bool {
  let outcome = self.child.try_wait() catch { _ => Some(-1) }
  match outcome {
    Some(_) => false
    None => true
  }
}

///|
/// 等待插件退出，返回退出码。
pub async fn PluginProcess::wait(self : PluginProcess) -> Int32 {
  self.child.wait() catch {
    _ => -1
  }
}
