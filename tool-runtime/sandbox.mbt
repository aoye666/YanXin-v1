///|
/// 沙箱错误。
pub(all) suberror SandboxError {
  SandboxError(message~ : String)
}

///|
fn sandbox_error(message : String) -> SandboxError {
  SandboxError::SandboxError(message~)
}

///|
/// 路径围栏：所有文件工具只能访问 `workspace` 下的路径。
///
/// 安全要点：
/// - 必须用 `realpath` 解析（而不是字符串前缀），否则 `../` 与**符号链接**都能逃逸；
/// - 目标不存在时，对**父目录**做 `realpath` 再拼文件名（否则 `write_file` 到新文件永远失败）；
/// - 拒绝空路径与 NUL 字符。
pub struct Sandbox {
  workspace : String
}

///|
pub async fn Sandbox::new(workspace : String) -> Sandbox raise SandboxError {
  guard workspace != "" else { raise sandbox_error("workspace 不能为空") }
  let resolved = @fs.realpath(workspace) catch {
    _ => raise sandbox_error("workspace 不存在：\{workspace}")
  }
  { workspace: resolved, }
}

///|
pub fn Sandbox::workspace(self : Sandbox) -> String {
  self.workspace
}

///|
/// 把相对路径解析成工作区内的绝对路径；越界抛错。
///
/// `path` 可以是相对（拼到 workspace 下）或绝对（必须在 workspace 内）。
pub async fn Sandbox::resolve(
  self : Sandbox,
  path : String,
) -> String raise SandboxError {
  guard path != "" else { raise sandbox_error("路径不能为空") }
  guard !path.contains("\u{0}") else {
    raise sandbox_error("路径含非法字符")
  }
  let candidate = if path.has_prefix("/") {
    path
  } else {
    self.workspace + "/" + path
  }
  // 先尝试 realpath（目标存在）
  let resolved = @fs.realpath(candidate) catch {
    _ => {
      // 目标不存在：对父目录 realpath 再拼文件名
      let parent = match candidate.rev_find("/") {
        Some(index) => candidate[:index].to_owned()
        None => "."
      }
      let name = match candidate.rev_find("/") {
        Some(index) => candidate[index + 1:].to_owned()
        None => candidate
      }
      let parent_resolved = @fs.realpath(parent) catch {
        _ => raise sandbox_error("父目录不存在：\{parent}")
      }
      parent_resolved + "/" + name
    }
  }
  // 校验在 workspace 内（`starts_with` 必须带 `/`，否则 `/tmp/ws2` 会骗过 `/tmp/ws`）
  let prefix = self.workspace + "/"
  guard resolved == self.workspace || resolved.has_prefix(prefix) else {
    raise sandbox_error("路径越界：\{path}")
  }
  resolved
}
