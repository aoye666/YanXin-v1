// Unix domain socket（UDS）传输层（native 首发）。
//
// 设计动机（对应 `docs/IPC.md` 的已知偏差）：
//   spec 要求 IPC 走 Unix domain socket，但 `moonbitlang/async@0.22.5` 的
//   `@socket` 只暴露 TCP 地址，且 `event_loop` / `fd_util` 在 `internal/` 下
//   无法跨项目 import。因此把建 socket / bind / listen / accept / connect
//   下沉到 `uds.c`，MoonBit 侧只拿裸 fd 并交给公开的 `@raw_fd.RawFdStream`
//   做异步读写，仍然与 event loop 集成。
//
// 约束：
//   - 仅 Linux / macOS 的 `sockaddr_un` 布局；Windows 命名管道留给第二里程碑。
//   - accept 是非阻塞 + 轮询（个人服务连接频率低，5ms 轮询成本可忽略）。

///|
/// UDS 传输错误（`message` 面向人读，含路径与 errno 语义）。
pub(all) suberror UdsError {
  UdsError(message~ : String)
}

///|
fn uds_error(message : String) -> UdsError {
  UdsError::UdsError(message~)
}

///|
/// `EAGAIN` 的正数形式，用于判断「暂时没有待处理连接」。
const ERRNO_EAGAIN : Int32 = 11

///|
/// accept 轮询间隔（毫秒）。个人服务连接频率低，5ms 延迟无感，
/// 且 `@async.sleep` 会让出 event loop 线程，不会空转烧 CPU。
const ACCEPT_POLL_MS : Int32 = 5

///|
#borrow(path)
extern "C" fn unix_listen_ffi(path : Bytes, path_len : Int32) -> Int32 = "yanxin_unix_listen"

///|
extern "C" fn unix_accept_ffi(listen_fd : Int32) -> Int32 = "yanxin_unix_accept"

///|
#borrow(path)
extern "C" fn unix_connect_ffi(path : Bytes, path_len : Int32) -> Int32 = "yanxin_unix_connect"

///|
extern "C" fn unix_close_ffi(fd : Int32) -> Unit = "yanxin_unix_close"

///|
#borrow(path)
extern "C" fn unix_unlink_ffi(path : Bytes, path_len : Int32) -> Int32 = "yanxin_unix_unlink"

///|
/// `struct sockaddr_un` 在 Linux x86_64 上的尺寸：2 字节 family + 108 字节 path。
pub const SOCKADDR_UN_SIZE : Int32 = 110

///|
/// 单个 socket 路径的最大字节数（留 1 字节给结尾 `\0`）。
pub const MAX_SOCKET_PATH_BYTES : Int32 = SOCKADDR_UN_SIZE - 2

///|
/// 把路径编码成 `sockaddr_un` 字节（纯逻辑，便于单测）。
///
/// 内存布局（小端）：
/// ```text
/// offset 0..1   : u16 sun_family = AF_UNIX (1)
/// offset 2..109 : char sun_path[108]，以 `\0` 结尾
/// ```
pub fn unix_addr(path : StringView) -> Bytes raise UdsError {
  let raw = @utf8.encode(path)
  guard raw.length() + 1 <= MAX_SOCKET_PATH_BYTES else {
    raise uds_error(
      "socket 路径过长（\{raw.length()} 字节，上限 \{MAX_SOCKET_PATH_BYTES - 1}）",
    )
  }
  let out : FixedArray[Byte] = FixedArray::make(SOCKADDR_UN_SIZE, b'\x00')
  out[0] = b'\x01'
  out[1] = b'\x00'
  for i = 0; i < raw.length(); i = i + 1 {
    out[2 + i] = raw[i]
  }
  Bytes::from_array(out[:])
}

///|
/// UDS 监听端。
pub struct UdsServer {
  fd : Int32
  path : String
}

///|
/// 在 `path` 上创建并监听一个 UDS。
///
/// 若路径上已有残留 socket 文件（上次异常退出），会先删除再绑定——
/// 这是 UDS 与 TCP 的一个关键差异：不会自动清理。
pub fn UdsServer::bind(path : String) -> UdsServer raise UdsError {
  let raw = @utf8.encode(path)
  let fd = unix_listen_ffi(raw, raw.length())
  guard fd >= 0 else {
    raise uds_error("监听 UDS 失败：\{path}（errno=\{-fd}）")
  }
  { fd, path, }
}

///|
/// 监听路径（便于日志与 doctor 展示）。
pub fn UdsServer::path(self : UdsServer) -> String {
  self.path
}

///|
/// 关闭监听并删除 socket 文件（幂等）。
pub fn UdsServer::close(self : UdsServer) -> Unit {
  unix_close_ffi(self.fd)
  let raw = @utf8.encode(self.path)
  ignore(unix_unlink_ffi(raw, raw.length()))
}

///|
/// 接受一个连接，返回可读写的 `UdsConn`。
pub async fn UdsServer::accept(self : UdsServer) -> UdsConn raise UdsError {
  for ;; {
    let fd = unix_accept_ffi(self.fd)
    if fd >= 0 {
      let stream = @raw_fd.RawFdStream::RawFdStream(fd) catch {
        _ => raise uds_error("包装连接 fd 失败：\{self.path}")
      }
      return UdsConn::{ stream, }
    }
    guard fd == -ERRNO_EAGAIN else {
      raise uds_error("accept 失败：\{self.path}（errno=\{-fd}）")
    }
    @async.sleep(ACCEPT_POLL_MS)
  }
}

///|
/// 已建立的 UDS 双向流。
///
/// 底层复用 `@raw_fd.RawFdStream`，因此天然支持 `read_until` / `write` /
/// `read_exactly` 等异步 IO 原语，且与 event loop 集成。
pub struct UdsConn {
  stream : @raw_fd.RawFdStream
}

///|
/// 主动连接一个 UDS。
pub async fn UdsConn::connect(path : String) -> UdsConn raise UdsError {
  let raw = @utf8.encode(path)
  let fd = unix_connect_ffi(raw, raw.length())
  guard fd >= 0 else {
    raise uds_error(
      "连接失败：\{path}（errno=\{-fd}；socket 文件不存在或无人监听）",
    )
  }
  let stream = @raw_fd.RawFdStream::RawFdStream(fd) catch {
    _ => raise uds_error("包装连接 fd 失败：\{path}")
  }
  UdsConn::{ stream, }
}

///|
pub fn UdsConn::close(self : UdsConn) -> Unit {
  self.stream.close()
}

///|
/// 读一行（含分隔符），EOF 返回 `None`。
pub async fn UdsConn::read_until(
  self : UdsConn,
  delimiter : StringView,
) -> String? {
  self.stream.read_until(delimiter)
}

///|
/// 写全部字节。
pub async fn UdsConn::write(self : UdsConn, data : Bytes) -> Unit {
  self.stream.write(data)
}
