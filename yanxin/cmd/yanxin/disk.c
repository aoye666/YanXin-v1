// 磁盘余量查询：`yanxin doctor` 的磁盘检查需要 statvfs(2)。
//
// MoonBit 标准库（async/fs）只暴露文件级别的 stat，没有文件系统级别的
// 可用空间，因此把这一次系统调用下沉到 C。路径由 MoonBit 侧以 UTF-8 字节
// 传入；这里自己复制一份并补 NUL，不依赖调用方传入的缓冲区是否可写。

#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/statvfs.h>

// 返回文件系统可用字节数（普通用户可用，对应 f_bavail）。
// 失败返回 -1（例如路径不存在或不是目录）。
int64_t yanxin_statvfs_free_bytes(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len < 0) return -1;
  char *buf = (char *)malloc((size_t)len + 1);
  if (buf == NULL) return -1;
  memcpy(buf, path, (size_t)len);
  buf[len] = '\0';
  struct statvfs st;
  int64_t result = -1;
  if (statvfs(buf, &st) == 0) {
    result = (int64_t)st.f_bavail * (int64_t)st.f_frsize;
  }
  free(buf);
  return result;
}

// 返回文件系统总字节数；失败返回 -1。
int64_t yanxin_statvfs_total_bytes(moonbit_bytes_t path, int32_t len) {
  if (path == NULL || len < 0) return -1;
  char *buf = (char *)malloc((size_t)len + 1);
  if (buf == NULL) return -1;
  memcpy(buf, path, (size_t)len);
  buf[len] = '\0';
  struct statvfs st;
  int64_t result = -1;
  if (statvfs(buf, &st) == 0) {
    result = (int64_t)st.f_blocks * (int64_t)st.f_frsize;
  }
  free(buf);
  return result;
}
