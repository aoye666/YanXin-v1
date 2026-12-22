///|
/// foundation 纯逻辑单测汇总包。
///
/// MoonBit 的单元测试惯例是跟包放在一起（`*_test.mbt`），各 foundation 包内已有
/// 大量单测；本包按 spec 的 `tests/unit` 布局补充跨包的纯逻辑用例
/// （IPC 编解码/消息上限、日志脱敏），不涉及真实 socket / 子进程 / 数据库。
pub fn suite_location() -> String {
  "tests/unit"
}
