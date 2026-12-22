///|
/// foundation 集成测试包（spec `tests/integration` 布局）。
///
/// 覆盖需要真实 UDS / 文件系统的集成路径：IPC 断线重连、IPC 队列背压与审计落盘、
/// 日志文件落盘与 14 天保留。运行入口：`scripts/test-foundation.sh`。
pub fn suite_location() -> String {
  "tests/integration"
}
