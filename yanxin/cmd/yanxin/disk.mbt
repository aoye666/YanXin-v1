///|
/// 磁盘余量：`yanxin doctor` 要报「还能写多少」，而 MoonBit 的 async/fs 只有
/// 文件级 stat，没有文件系统级的可用空间。这里通过 `disk.c` 调 statvfs(2)。
///
/// 取不到时返回 `None`，调用方按「未知」处理，不编造数字。

///|
/// 64 MiB：低于这个值就认为磁盘余量不足，doctor 的 `ok` 会变 false。
///
/// 阈值只用于「提示 + 退出码」，不会阻止任何写入。
pub let min_disk_free_bytes : Int64 = 67108864L

///|
#borrow(path)
extern "C" fn statvfs_free_bytes_ffi(
  path : Bytes,
  len : Int32,
) -> Int64 = "yanxin_statvfs_free_bytes"

///|
#borrow(path)
extern "C" fn statvfs_total_bytes_ffi(
  path : Bytes,
  len : Int32,
) -> Int64 = "yanxin_statvfs_total_bytes"

///|
/// 路径所在文件系统的可用字节数；statvfs 失败返回 `None`。
pub fn disk_free_bytes(path : String) -> Int64? {
  let bytes = @utf8.encode(path)
  let value = statvfs_free_bytes_ffi(bytes, bytes.length())
  if value < 0L {
    None
  } else {
    Some(value)
  }
}

///|
/// 路径所在文件系统的总字节数；statvfs 失败返回 `None`。
pub fn disk_total_bytes(path : String) -> Int64? {
  let bytes = @utf8.encode(path)
  let value = statvfs_total_bytes_ffi(bytes, bytes.length())
  if value < 0L {
    None
  } else {
    Some(value)
  }
}

///|
/// 对一个（可能还不存在的）目录取磁盘信息：向上找第一个存在的祖先目录。
///
/// 返回 `(可用字节, 总字节)`；全部祖先都不存在或 statvfs 失败时返回 `None`。
pub async fn disk_space_for_dir(path : String) -> (Int64, Int64)? {
  for dir in ancestor_dirs(path, 32) {
    if @fs.exists(dir) {
      match (disk_free_bytes(dir), disk_total_bytes(dir)) {
        (Some(free), Some(total)) => return Some((free, total))
        _ => ()
      }
    }
  }
  None
}

///|
test "disk_free_bytes：存在的路径能读到余量，不存在的路径返回 None" {
  match disk_free_bytes("/") {
    Some(free) => assert_true(free >= 0L)
    None => fail("statvfs 对 / 应当成功")
  }
  assert_true(disk_free_bytes("/yanxin-ops-definitely-missing") is None)
}

///|
async test "disk_space_for_dir：缺失目录回退到存在的祖先" {
  let root = @fs.tmpdir(prefix="yanxin-ops-disk-")
  let nested = root + "/a/b/c"
  match disk_space_for_dir(nested) {
    Some((free, total)) => {
      assert_true(free >= 0L)
      assert_true(total >= free)
    }
    None => fail("应当能回到存在的祖先目录读到磁盘信息")
  }
  @fs.rmdir(root, recursive=true)
}
