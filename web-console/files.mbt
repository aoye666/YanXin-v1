///|
/// 工作区文件浏览（带路径围栏）。
///
/// 所有路径必须落在 `workspace` 内：先 `realpath`，不存在则解析父目录再拼文件名。
pub async fn resolve_workspace_path(
  workspace : String,
  path : String,
) -> String raise ConsoleError {
  guard path != "" else { raise console_error("路径不能为空") }
  guard !path.contains("\u{0}") else {
    raise console_error("路径含非法字符")
  }
  let candidate = if path.has_prefix("/") {
    path
  } else {
    workspace + "/" + path
  }
  let resolved = @fs.realpath(candidate) catch {
    _ => {
      let parent = match candidate.rev_find("/") {
        Some(index) => candidate[:index].to_owned()
        None => workspace
      }
      let name = match candidate.rev_find("/") {
        Some(index) => candidate[index + 1:].to_owned()
        None => candidate
      }
      let parent_resolved = @fs.realpath(parent) catch {
        _ => raise console_error("父目录不存在：\{parent}")
      }
      parent_resolved + "/" + name
    }
  }
  let prefix = workspace + "/"
  guard resolved == workspace || resolved.has_prefix(prefix) else {
    raise console_error("路径越界：\{path}")
  }
  resolved
}

///|
/// 列出工作区目录项。
pub async fn list_files(
  workspace : String,
  path : String,
) -> Array[Json] raise ConsoleError {
  let resolved = resolve_workspace_path(workspace, path) catch { e => raise e }
  let entries = @fs.readdir(resolved) catch {
    _ => raise console_error("读取目录失败：\{path}")
  }
  let items : Array[Json] = []
  for entry in entries {
    items.push(Json::object({ "name": Json::string(entry) }))
  }
  items
}

///|
/// 读工作区文本文件。
pub async fn read_file(
  workspace : String,
  path : String,
) -> String raise ConsoleError {
  let resolved = resolve_workspace_path(workspace, path) catch { e => raise e }
  let data = @fs.read_file(resolved) catch {
    _ => raise console_error("读取文件失败：\{path}")
  }
  data.text() catch {
    _ => raise console_error("读取文件失败：\{path}")
  }
}
