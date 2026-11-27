// 研心 Unix domain socket 的 C 适配层。
//
// 为什么需要这个文件：
//   `moonbitlang/async@0.22.5` 的 `@socket` 只暴露 IPv4 / IPv6 地址
//   （`Addr::new(ip, port)`），没有 Unix domain socket 的公开 API；
//   而它的 `@event_loop.IoHandle` / `@fd_util` 都在 `internal/` 下，
//   受 MoonBit internal 可见性规则限制，本仓库无法 import。
//
// 因此这里把「建 socket / bind / listen / accept / connect」全部下沉到 C，
//   MoonBit 侧只拿回裸 fd，再用公开的 `@raw_fd.RawFdStream` 做异步读写，
//   从而仍然与 event loop 集成。
//
// 约定：返回负数表示失败，绝对值是 errno 的正数形式（便于上层给出可读错误）。

#include <moonbit.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

// 把 MoonBit 的字节数组填进 `sockaddr_un`。成功返回 0，失败返回 -errno。
static int32_t fill_unix_addr(
  struct sockaddr_un *addr,
  const char *path,
  int32_t len
) {
  if (len <= 0 || len >= (int32_t)sizeof(addr->sun_path)) {
    return -ENAMETOOLONG;
  }
  memset(addr, 0, sizeof(*addr));
  addr->sun_family = AF_UNIX;
  memcpy(addr->sun_path, path, (size_t)len);
  return 0;
}

// 创建监听端：socket → 清理残留 → bind → listen → 设 nonblocking。
// 成功返回 listen fd（>= 0），失败返回 -errno。
MOONBIT_FFI_EXPORT
int32_t yanxin_unix_listen(moonbit_bytes_t path, int32_t path_len) {
  struct sockaddr_un addr;
  int32_t rc = fill_unix_addr(&addr, (const char *)path, path_len);
  if (rc != 0) {
    return rc;
  }
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0) {
    return -errno;
  }
  // UDS 不会自动清理上次异常退出的 socket 文件。
  if (unlink(addr.sun_path) < 0 && errno != ENOENT) {
    int32_t err = -errno;
    close(fd);
    return err;
  }
  if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    int32_t err = -errno;
    close(fd);
    return err;
  }
  if (listen(fd, 128) < 0) {
    int32_t err = -errno;
    close(fd);
    return err;
  }
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags >= 0) {
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);
  }
  return fd;
}

// 非阻塞 accept。成功返回连接 fd（>= 0），无待处理连接返回 -EAGAIN，其他失败 -errno。
MOONBIT_FFI_EXPORT
int32_t yanxin_unix_accept(int32_t listen_fd) {
  int fd = accept(listen_fd, NULL, NULL);
  if (fd < 0) {
    return -errno;
  }
  // 连接 fd 也设为 nonblocking，交给 `RawFdStream` 做异步 IO。
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags >= 0) {
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);
  }
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  return fd;
}

// 主动连接。成功返回连接 fd（>= 0），失败返回 -errno。
// 本地 UDS 的 connect 是微秒级，阻塞可接受。
MOONBIT_FFI_EXPORT
int32_t yanxin_unix_connect(moonbit_bytes_t path, int32_t path_len) {
  struct sockaddr_un addr;
  int32_t rc = fill_unix_addr(&addr, (const char *)path, path_len);
  if (rc != 0) {
    return rc;
  }
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0) {
    return -errno;
  }
  if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    int32_t err = -errno;
    close(fd);
    return err;
  }
  return fd;
}

// 关闭 fd（幂等）。
MOONBIT_FFI_EXPORT
void yanxin_unix_close(int32_t fd) {
  if (fd >= 0) {
    close(fd);
  }
}

// 删除 socket 文件（幂等）。成功或不存在返回 0，其他返回 -errno。
MOONBIT_FFI_EXPORT
int32_t yanxin_unix_unlink(moonbit_bytes_t path, int32_t path_len) {
  char buf[256];
  if (path_len < 0 || path_len >= (int32_t)sizeof(buf)) {
    return -ENAMETOOLONG;
  }
  memcpy(buf, (const char *)path, (size_t)path_len);
  buf[path_len] = '\0';
  if (unlink(buf) < 0 && errno != ENOENT) {
    return -errno;
  }
  return 0;
}
