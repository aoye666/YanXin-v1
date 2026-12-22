// 研心 PTY（伪终端）C 适配层。
//
// 为什么需要这个文件：
//   `tool-runtime` 的交互式终端工具需要 PTY（真实 tty 语义：行编辑、信号、
//   窗口尺寸、`isatty` 为 true 的程序行为），而 `moonbitlang/async@0.22.5`
//   只有 pipe + 进程 spawn，没有 PTY 概念。
//
// 实现路径（POSIX，不依赖 glibc 的 `openpty`/`libutil`）：
//   `posix_openpt` → `grantpt` → `unlockpt` → `ptsname` → `fork` → 子进程
//   `setsid` + `TIOCSCTTY` + `dup2` 到 0/1/2 → `execl("/bin/sh", "-c", cmd)`。
//   fork 后只做 async-signal-safe 调用，符合多线程（event loop 线程池）下的安全约束。
//
// 约定：返回负数表示失败，绝对值是 errno 的正数形式。

// 特性宏必须在任何 include 之前定义：
//   - `_XOPEN_SOURCE` 让 musl / glibc 暴露 `posix_openpt` / `grantpt` / `unlockpt` / `ptsname`；
//   - `_GNU_SOURCE` 让 `TIOCSCTTY` / `TIOCSWINSZ` 可见。
#define _XOPEN_SOURCE 600
#define _GNU_SOURCE
#define _DEFAULT_SOURCE

#include <moonbit.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

// 生成 PTY 对并启动一个 shell。
//
// 返回值打包 master_fd 与子进程 pid：低 32 位 = master_fd，高 32 位 = pid。
// 失败返回负的 -errno（调用方先判负）。
MOONBIT_FFI_EXPORT
int64_t yanxin_pty_spawn(moonbit_bytes_t command, int32_t command_len) {
  if (command_len < 0) {
    return -EINVAL;
  }
  char *cmd = (char *)malloc((size_t)command_len + 1);
  if (cmd == NULL) {
    return -ENOMEM;
  }
  memcpy(cmd, (const char *)command, (size_t)command_len);
  cmd[command_len] = '\0';

  int master = posix_openpt(O_RDWR | O_NOCTTY);
  if (master < 0) {
    int32_t err = -errno;
    free(cmd);
    return err;
  }
  if (grantpt(master) < 0) {
    int32_t err = -errno;
    close(master);
    free(cmd);
    return err;
  }
  if (unlockpt(master) < 0) {
    int32_t err = -errno;
    close(master);
    free(cmd);
    return err;
  }
  char *slave_name = ptsname(master);
  if (slave_name == NULL) {
    int32_t err = -errno;
    close(master);
    free(cmd);
    return err;
  }
  // `ptsname` 返回静态缓冲；先拷贝出来再 fork。
  char slave_path[256];
  strncpy(slave_path, slave_name, sizeof(slave_path) - 1);
  slave_path[sizeof(slave_path) - 1] = '\0';

  pid_t pid = fork();
  if (pid < 0) {
    int32_t err = -errno;
    close(master);
    free(cmd);
    return err;
  }
  if (pid == 0) {
    // 子进程：只做 async-signal-safe 调用，然后 exec。
    setsid();
    int slave = open(slave_path, O_RDWR);
    if (slave < 0) {
      _exit(127);
    }
    ioctl(slave, TIOCSCTTY, 0);
    dup2(slave, STDIN_FILENO);
    dup2(slave, STDOUT_FILENO);
    dup2(slave, STDERR_FILENO);
    if (slave > STDERR_FILENO) {
      close(slave);
    }
    close(master);
    execl("/bin/sh", "sh", "-c", cmd, (char *)NULL);
    _exit(127);
  }

  // 父进程
  free(cmd);
  int flags = fcntl(master, F_GETFL, 0);
  if (flags >= 0) {
    fcntl(master, F_SETFL, flags | O_NONBLOCK);
  }
  fcntl(master, F_SETFD, FD_CLOEXEC);

  return ((int64_t)(uint32_t)pid << 32) | (int64_t)(uint32_t)master;
}

// 调整终端窗口尺寸。成功返回 0，失败 -errno。
MOONBIT_FFI_EXPORT
int32_t yanxin_pty_resize(int32_t master, int32_t rows, int32_t cols) {
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_row = (unsigned short)rows;
  ws.ws_col = (unsigned short)cols;
  if (ioctl(master, TIOCSWINSZ, &ws) < 0) {
    return -errno;
  }
  return 0;
}

// 等待子进程退出。
// 已退出返回退出码（>= 0，被信号杀死返回 128+signo）；
// `nohang=1` 且子进程仍在运行时返回 -EAGAIN；其他失败返回 -errno。
MOONBIT_FFI_EXPORT
int32_t yanxin_pty_wait(int32_t pid, int32_t nohang) {
  int status = 0;
  pid_t ret = waitpid((pid_t)pid, &status, nohang ? WNOHANG : 0);
  if (ret < 0) {
    return -errno;
  }
  if (ret == 0) {
    return -EAGAIN;
  }
  if (WIFEXITED(status)) {
    return WEXITSTATUS(status);
  }
  if (WIFSIGNALED(status)) {
    return 128 + WTERMSIG(status);
  }
  return -1;
}

// 向子进程发送信号。成功返回 0，失败 -errno。
MOONBIT_FFI_EXPORT
int32_t yanxin_pty_kill(int32_t pid, int32_t sig) {
  if (kill((pid_t)pid, sig) < 0) {
    return -errno;
  }
  return 0;
}

// 关闭 master fd（幂等）。
MOONBIT_FFI_EXPORT
void yanxin_pty_close(int32_t master) {
  if (master >= 0) {
    close(master);
  }
}

// 直接向 master 写入（等价于用户键入）。非阻塞 fd 上小写入一次完成；
// 返回实际写入字节数，失败返回 -errno。绕开异步事件循环对字符设备的调度。
MOONBIT_FFI_EXPORT
int32_t yanxin_pty_write(int32_t master, moonbit_bytes_t data, int32_t len) {
  if (master < 0 || len < 0) {
    return -EINVAL;
  }
  int32_t total = 0;
  while (total < len) {
    ssize_t n = write(master, (const char *)data + total, (size_t)(len - total));
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      if (errno == EAGAIN || errno == EWOULDBLOCK) {
        // 写缓冲满：返回已写部分，调用方可重试。
        return total;
      }
      return -errno;
    }
    total += (int32_t)n;
  }
  return total;
}

// 从 master 非阻塞读一段输出。返回字节数；无数据(EAGAIN)返回 0；EOF/错误返回 -errno。
// 调用方把 0 当作「本轮无输出」，负数当作错误/EOF。
MOONBIT_FFI_EXPORT
int32_t yanxin_pty_read(int32_t master, moonbit_bytes_t buf, int32_t max_len) {
  if (master < 0 || max_len <= 0) {
    return -EINVAL;
  }
  ssize_t n = read(master, (char *)buf, (size_t)max_len);
  if (n < 0) {
    if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
      return 0;
    }
    return -errno;
  }
  return (int32_t)n;
}
