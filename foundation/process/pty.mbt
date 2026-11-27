// PTY（伪终端）会话（native 首发）。
//
// 用途：`tool-runtime` 的交互式终端工具需要真实 tty 语义
// （行编辑、信号、窗口尺寸、`isatty` 为 true 的程序行为）。
// `moonbitlang/async@0.22.5` 只有 pipe + 进程 spawn，没有 PTY 概念，
// 因此把 `posix_openpt` / `fork` / `TIOCSCTTY` / `exec` 下沉到 `pty.c`，
// MoonBit 侧用公开的 `@raw_fd.RawFdStream` 做异步读写。
//
// 已知偏差：
//   - 子进程固定用 `/bin/sh -c <command>` 启动；结构化 argv 在 `tool-runtime` 再补。
//   - 仅 Linux / macOS；Windows 的 ConPTY 留给第二里程碑。

///|
/// PTY 会话错误。
pub(all) suberror PtyError {
  PtyError(message~ : String)
}

///|
fn pty_error(message : String) -> PtyError {
  PtyError::PtyError(message~)
}

///|
/// `EAGAIN` 的正数形式（子进程仍在运行）。
const ERRNO_EAGAIN : Int32 = 11

///|
/// 等待子进程的轮询间隔（毫秒）。
const WAIT_POLL_MS : Int32 = 10

///|
#borrow(command)
extern "C" fn pty_spawn_ffi(command : Bytes, command_len : Int32) -> Int64 = "yanxin_pty_spawn"

///|
extern "C" fn pty_resize_ffi(
  master : Int32,
  rows : Int32,
  cols : Int32,
) -> Int32 = "yanxin_pty_resize"

///|
extern "C" fn pty_wait_ffi(pid : Int32, nohang : Int32) -> Int32 = "yanxin_pty_wait"

///|
extern "C" fn pty_kill_ffi(pid : Int32, sig : Int32) -> Int32 = "yanxin_pty_kill"

///|
extern "C" fn pty_close_ffi(master : Int32) -> Unit = "yanxin_pty_close"

///|
/// 一个 PTY 会话：master 端（本进程）+ 子进程（shell）。
pub struct PtySession {
  master : Int32
  pid : Int32
  stream : @raw_fd.RawFdStream
}

///|
/// 启动一个 shell 并挂到新 PTY 上。
///
/// `command` 会以 `/bin/sh -c` 执行（例如 `"bash"` 得到交互式 shell，
/// `"echo hi"` 得到一次性命令）。
pub async fn PtySession::spawn(command : String) -> PtySession raise PtyError {
  let cmd_bytes = @utf8.encode(command)
  // C 侧把 master_fd（低 32 位）与 pid（高 32 位）打包成一个 int64。
  let packed = pty_spawn_ffi(cmd_bytes, cmd_bytes.length())
  guard packed >= 0L else {
    raise pty_error("创建 PTY 失败（errno=\{(-packed).to_int()}）")
  }
  let master = (packed & 0xFFFFFFFFL).to_int()
  let pid = (packed >> 32).to_int()
  let stream = @raw_fd.RawFdStream::RawFdStream(master) catch {
    _ => raise pty_error("包装 PTY master fd 失败")
  }
  { master, pid, stream, }
}

///|
/// 子进程 pid（用于日志与审计）。
pub fn PtySession::pid(self : PtySession) -> Int32 {
  self.pid
}

///|
/// 向终端写入（等价于用户键入）。
pub async fn PtySession::write(self : PtySession, data : Bytes) -> Unit {
  self.stream.write(data)
}

///|
/// 读一段输出；EOF 返回 `None`。
pub async fn PtySession::read_some(
  self : PtySession,
  max_len~ : Int32 = 4096,
) -> Bytes? {
  self.stream.read_some(max_len~)
}

///|
/// 调整终端窗口尺寸（PTY 的 `TIOCSWINSZ`）。
pub fn PtySession::resize(
  self : PtySession,
  rows~ : Int32,
  cols~ : Int32,
) -> Unit raise PtyError {
  let rc = pty_resize_ffi(self.master, rows, cols)
  guard rc == 0 else {
    raise pty_error("调整终端尺寸失败（errno=\{-rc}）")
  }
}

///|
/// 非阻塞查询子进程是否退出；仍在运行返回 `None`。
pub fn PtySession::try_wait(self : PtySession) -> Int32? {
  let rc = pty_wait_ffi(self.pid, 1)
  if rc == -ERRNO_EAGAIN {
    None
  } else {
    Some(rc)
  }
}

///|
/// 等待子进程退出，返回退出码（被信号杀死返回 128 + signo）。
pub async fn PtySession::wait(self : PtySession) -> Int32 {
  for ;; {
    let rc = pty_wait_ffi(self.pid, 1)
    if rc != -ERRNO_EAGAIN {
      return rc
    }
    @async.sleep(WAIT_POLL_MS)
  }
}

///|
/// 向子进程发信号（默认 `SIGTERM`）。
pub fn PtySession::kill(self : PtySession, signal~ : Int32 = 15) -> Unit {
  ignore(pty_kill_ffi(self.pid, signal))
}

///|
/// 关闭 master 端（子进程可能仍在运行，需自行 `wait` / `kill`）。
pub fn PtySession::close(self : PtySession) -> Unit {
  pty_close_ffi(self.master)
}
