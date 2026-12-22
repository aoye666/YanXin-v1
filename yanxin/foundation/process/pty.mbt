// PTY（伪终端）会话（native 首发）。
//
// 用途：`tool-runtime` 的交互式终端工具需要真实 tty 语义
// （行编辑、信号、窗口尺寸、`isatty` 为 true 的程序行为）。
// `moonbitlang/async@0.22.5` 只有 pipe + 进程 spawn，没有 PTY 概念，
// 因此把 `posix_openpt` / `fork` / `TIOCSCTTY` / `exec` 下沉到 `pty.c`，
// master 端读写也用 C 的非阻塞裸 IO（见下）。
//
// 已知偏差：
//   - 子进程固定用 `/bin/sh -c <command>` 启动；结构化 argv 在 `tool-runtime` 再补。
//   - 仅 Linux / macOS；Windows 的 ConPTY 留给第二里程碑。
//
// master 端读写直接用 C 的非阻塞 read(2)/write(2)（`pty_read_ffi`/`pty_write_ffi`），
// 不走异步事件循环：PTY master 是字符设备，事件循环对它的调度不可靠，
// 而终端是「轮询读 + 同步写」模型，非阻塞裸 IO 正好匹配（见 pty.c 注释）。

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
#borrow(data)
extern "C" fn pty_write_ffi(master : Int32, data : Bytes, len : Int32) -> Int32 = "yanxin_pty_write"

///|
#borrow(buf)
extern "C" fn pty_read_ffi(
  master : Int32,
  buf : Bytes,
  max_len : Int32,
) -> Int32 = "yanxin_pty_read"

///|
/// 一个 PTY 会话：master 端（本进程）+ 子进程（shell）。
pub struct PtySession {
  master : Int32
  pid : Int32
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
  { master, pid, }
}

///|
/// 子进程 pid（用于日志与审计）。
pub fn PtySession::pid(self : PtySession) -> Int32 {
  self.pid
}

///|
/// 向终端写入（等价于用户键入）。同步非阻塞写；失败抛 `PtyError`。
pub async fn PtySession::write(
  self : PtySession,
  data : Bytes,
) -> Unit raise PtyError {
  let n = pty_write_ffi(self.master, data, data.length())
  guard n >= 0 else { raise pty_error("写入终端失败（errno=\{-n}）") }
}

///|
/// 读一段输出；本轮无数据 / EOF 返回 `None`（非阻塞，供轮询）。
pub async fn PtySession::read_some(
  self : PtySession,
  max_len~ : Int32 = 4096,
) -> Bytes? {
  let buf = Bytes::make(max_len, 0)
  let n = pty_read_ffi(self.master, buf, max_len)
  if n > 0 {
    Some(buf[:n].to_owned())
  } else {
    None
  }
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
