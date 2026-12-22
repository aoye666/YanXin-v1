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
/// readdir 成功即目录（含空目录）；对普通文件 readdir 报 ENOTDIR → 非目录。
async fn probe_dir(path : String) -> Bool noraise {
  let _ = @fs.readdir(path) catch { _ => return false }
  true
}

///|
/// 列出工作区目录项（带 is_dir 标记，供文件管理器区分目录/文件）。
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
    items.push(
      Json::object({
        "name": Json::string(entry),
        "is_dir": Json::boolean(probe_dir(resolved + "/" + entry)),
      }),
    )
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

///|
/// 写工作区文本文件（路径围栏；不存在则创建）。
pub async fn write_file(
  workspace : String,
  path : String,
  content : String,
) -> Unit raise ConsoleError {
  let resolved = resolve_workspace_path(workspace, path) catch { e => raise e }
  @fs.write_file(
    resolved,
    @utf8.encode(content),
    append=false,
    create_mode=@fs.CreateMode::OpenOrCreate,
    permission=384,
  ) catch {
    _ => raise console_error("写入文件失败：\{path}")
  }
}

///|
/// 在工作区内新建目录（路径围栏）。
pub async fn make_dir(
  workspace : String,
  path : String,
) -> Unit raise ConsoleError {
  let resolved = resolve_workspace_path(workspace, path) catch { e => raise e }
  @fs.mkdir(resolved, recursive=true, allow_exist=true) catch {
    _ => raise console_error("创建目录失败：\{path}")
  }
}

///|
/// 删除工作区内文件 / 目录（路径围栏；目录递归）。
pub async fn delete_path(
  workspace : String,
  path : String,
) -> Unit raise ConsoleError {
  guard path != "" && path != "." else {
    raise console_error("不能删除根目录")
  }
  let resolved = resolve_workspace_path(workspace, path) catch { e => raise e }
  if probe_dir(resolved) {
    @fs.rmdir(resolved, recursive=true) catch {
      _ => raise console_error("删除目录失败：\{path}")
    }
  } else {
    @fs.remove(resolved) catch {
      _ => raise console_error("删除文件失败：\{path}")
    }
  }
}
