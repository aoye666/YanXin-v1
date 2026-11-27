// 启用 FTS5 的 SQLite 编译单元。
//
// 为什么需要这个文件：
//   项目 vendored 的 `sqlite3.c` amalgamation 里，FTS5 的源码受
//   `#if !defined(SQLITE_CORE) || defined(SQLITE_ENABLE_FTS5)` 保护。
//   实测默认构建下 FTS5 不可用（`CREATE VIRTUAL TABLE ... USING fts5`
//   报错），说明实际编译走了「FTS5 关闭」的分支。
//
//   MoonBit 的 `native-stub` 只接受源文件列表，不支持传 `-D` 编译选项，
//   因此用一个薄包装单元在 include 之前定义宏。`sqlite3.c` 本身不改动
//   （便于将来整体升级 amalgamation）。
#define SQLITE_ENABLE_FTS5 1
#include "sqlite3.c"
