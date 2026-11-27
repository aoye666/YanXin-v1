///|
/// 插件进程错误。
pub(all) suberror PluginProcessError {
  PluginProcessError(message~ : String)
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
  client : @ipc.IpcClient
  socket_path : String
  mut next_id : Int32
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
/// 启动插件：spawn 进程 → 等 socket 文件出现 → 连接 → 返回可用的 `PluginProcess`。
///
/// 失败路径都会 kill 子进程，避免泄漏。
pub async fn spawn_plugin(
  group : @async.TaskGroup[Unit],
  manifest : Manifest,
  data_dir : String,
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
  // 等 socket 文件出现
  let mut waited : Int32 = 0
  while waited < LISTEN_TIMEOUT_MS {
    let ready = @fs.exists(socket_path) catch { _ => false }
    if ready {
      break
    }
    @async.sleep(POLL_INTERVAL_MS)
    waited = waited + POLL_INTERVAL_MS
  }
  let ready = @fs.exists(socket_path) catch { _ => false }
  if !ready {
    @proc.Process::cancel(child)
    raise process_error(
      "插件未在 \{LISTEN_TIMEOUT_MS}ms 内监听：\{socket_path}",
    )
  }
  let client = @ipc.IpcClient::connect(socket_path) catch {
    _ => {
      @proc.Process::cancel(child)
      raise process_error("连接插件失败：\{socket_path}")
    }
  }
  { manifest, child, client, socket_path, next_id: 1, }
}

///|
/// 发一个 RPC 请求并返回 `result`；`error` 非空时抛错。
pub async fn PluginProcess::call(
  self : PluginProcess,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 10_000,
) -> Json raise PluginProcessError {
  let id = self.next_id
  self.next_id = self.next_id + 1
  let result = @ipc.IpcClient::request(
    self.client,
    id,
    method_name,
    params,
    timeout_ms~,
  ) catch {
    _ => raise process_error("插件 RPC 失败：\{method_name}")
  }
  result
}

///|
/// 停止插件：发 `plugin/stop`（尽力）→ 等退出 → 清理 socket 文件。
pub async fn PluginProcess::stop(self : PluginProcess) -> Unit {
  let _ = @ipc.IpcClient::request(
    self.client,
    0,
    "plugin/stop",
    Json::null(),
    timeout_ms=2000,
  ) catch {
    _ => Json::null()
  }
  self.client.close()
  @proc.Process::cancel(self.child) catch {
    _ => ()
  }
  let _ = @fs.remove(self.socket_path) catch { _ => () }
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
