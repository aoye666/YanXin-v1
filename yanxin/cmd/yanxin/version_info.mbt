///|
/// 版本与构建信息的解析。
///
/// `yanxin version` 以前把版本号和 git sha 硬编码成 `0.1.0` / `dev`，
/// 和仓库里的 `yanxin/VERSION`、真实提交都对不上。现在全部从真实来源取：
///
/// - 版本：可执行文件目录及其上级、当前目录及其上级里的 `VERSION`
///   （发行包里是 `<prefix>/<version>/VERSION`，仓库里是 `yanxin/VERSION`）。
///   内容必须是合法语义版本，否则当作没找到。
/// - git sha：发行包里的 `GIT_SHA`（构建脚本写入），否则从工作树的 `.git`
///   读 `HEAD`（支持 detached HEAD、packed-refs、worktree / submodule）。
/// - 渠道：`YANXIN_CHANNEL` 环境变量，默认 `stable`。
///
/// 找不到就报 `unknown`，不编造。

///|
/// 版本信息。`*_source` 记录取值来源（文件路径或 `unknown`），方便排查
/// 「为什么版本号不对」。
pub struct VersionInfo {
  version : String
  version_source : String
  git_sha : String
  git_sha_source : String
  channel : String
} derive(Eq, Debug)

///|
/// 去掉首尾空白（含 `\r`）：`VERSION` 可能被 Windows 编辑器写成 CRLF。
pub fn trim_ws(text : String) -> String {
  text.trim_space().to_owned()
}

///|
/// 读文本文件并去掉首尾空白；不存在 / 不可读 / 内容空白都返回 `None`。
pub async fn read_trimmed(path : String) -> String? {
  // 祖先路径可能是普通文件（例如发行包里 `bin/yanxin` 是二进制，探测
  // `bin/yanxin/VERSION` 会得到 ENOTDIR）。`@fs.exists` 在这种路径上会抛错，
  // 这里当「不存在」处理，不能让它冒到 CLI 顶层。
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return None
  }
  let data = @fs.read_file(path) catch { _ => return None }
  let text = data.text() catch { _ => return None }
  let trimmed = trim_ws(text)
  if trimmed == "" {
    None
  } else {
    Some(trimmed)
  }
}

///|
/// 父目录。`/x` 的父目录是 `/`，没有 `/` 的相对路径返回 `.`。
pub fn parent_dir(path : String) -> String {
  let mut current = path
  while current.length() > 1 && current.has_suffix("/") {
    current = current.substring(end=current.length() - 1)
  }
  match current.rev_find("/") {
    Some(0) => "/"
    Some(index) => current.substring(end=index)
    None => "."
  }
}

///|
/// 从 `start` 起向上取至多 `max_depth` 层目录（含 `start` 本身）。
pub fn ancestor_dirs(start : String, max_depth : Int32) -> Array[String] {
  let out : Array[String] = []
  let mut current = start
  for _ in 0..<max_depth {
    if current == "" {
      break
    }
    out.push(current)
    if current == "/" || current == "." {
      break
    }
    current = parent_dir(current)
  }
  out
}

///|
/// 搜索根：可执行文件目录的各级祖先在前，当前目录的各级祖先在后，去重。
pub fn search_roots(
  exe_dir : String?,
  cwd : String?,
  max_depth~ : Int32 = 8,
) -> Array[String] {
  let roots : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  let sources : Array[String] = []
  match exe_dir {
    Some(dir) => sources.push(dir)
    None => ()
  }
  match cwd {
    Some(dir) => sources.push(dir)
    None => ()
  }
  for source in sources {
    for dir in ancestor_dirs(source, max_depth) {
      if !seen.contains(dir) {
        seen[dir] = true
        roots.push(dir)
      }
    }
  }
  roots
}

///|
/// 在搜索根里按 `names` 找第一个存在且内容非空的文件，返回它的路径。
pub async fn find_first_file(
  roots : Array[String],
  names : Array[String],
) -> String? {
  for root in roots {
    for name in names {
      let path = @platform.join([root, name])
      match read_trimmed(path) {
        Some(_) => return Some(path)
        None => ()
      }
    }
  }
  None
}

///|
/// 找版本文件，返回 `(版本号, 文件路径)`。内容不是合法语义版本的 `VERSION`
/// 会被跳过，继续往上找——不把垃圾内容当版本号显示。
pub async fn find_version_file(roots : Array[String]) -> (String, String)? {
  for root in roots {
    for name in ["VERSION", "yanxin/VERSION"] {
      let path = @platform.join([root, name])
      match read_trimmed(path) {
        Some(text) =>
          match parse_semver(text) {
            Some(_) => return Some((text, path))
            None => ()
          }
        None => ()
      }
    }
  }
  None
}

///|
/// git sha 看起来像不像 sha（7~64 位十六进制）。
pub fn is_sha_like(text : String) -> Bool {
  let length = text.length()
  length >= 7 && length <= 64 && text.iter().all(is_ascii_hex)
}

///|
/// `.git/HEAD` 的两种形态：指向符号引用，或直接是提交（detached HEAD）。
pub enum GitHead {
  Ref(String)
  Detached(String)
} derive(Eq, Debug)

///|
/// 解析 `.git/HEAD` 的内容。
pub fn parse_git_head(text : String) -> GitHead? {
  let trimmed = trim_ws(text)
  if trimmed == "" {
    return None
  }
  match trimmed.strip_prefix("ref:") {
    Some(rest) => {
      let ref_name = trim_ws(rest.to_owned())
      if ref_name == "" {
        None
      } else {
        Some(GitHead::Ref(ref_name))
      }
    }
    None => if is_sha_like(trimmed) { Some(GitHead::Detached(trimmed)) } else { None }
  }
}

///|
/// 从 `packed-refs` 的内容里查 `ref_name` 对应的提交。
pub fn lookup_packed_ref(packed : String, ref_name : String) -> String? {
  for line in packed.split("\n") {
    let entry = trim_ws(line.to_owned())
    if entry == "" || entry.has_prefix("#") || entry.has_prefix("^") {
      continue
    }
    match entry.split_once(" ") {
      Some((sha, name)) =>
        if trim_ws(name.to_owned()) == ref_name && is_sha_like(sha.to_owned()) {
          return Some(sha.to_owned())
        }
      None => ()
    }
  }
  None
}

///|
/// 解析 `.git` 入口：目录直接用；内容是 `gitdir: <path>` 的文件
/// （worktree / submodule）返回它指向的 git 目录。
pub async fn resolve_git_dir(entry : String) -> String? {
  match @fs.kind(entry) {
    @fs.FileKind::Directory => Some(entry)
    @fs.FileKind::Regular =>
      match read_trimmed(entry) {
        Some(text) =>
          match text.strip_prefix("gitdir:") {
            Some(rest) => {
              let target = trim_ws(rest.to_owned())
              if target == "" {
                None
              } else if target.has_prefix("/") {
                Some(target)
              } else {
                Some(@platform.join([parent_dir(entry), target]))
              }
            }
            None => None
          }
        None => None
      }
    _ => None
  }
}

///|
/// 在 git 目录里读 `ref_name` 指向的提交：先 `<gitdir>/<ref>`，再
/// `commondir` 里的同名 ref（worktree），最后 `packed-refs`。
pub async fn read_git_ref(git_dir : String, ref_name : String) -> String? {
  let direct = read_trimmed(@platform.join([git_dir, ref_name]))
  match direct {
    Some(sha) => return if is_sha_like(sha) { Some(sha) } else { None }
    None => ()
  }
  let common = match read_trimmed(@platform.join([git_dir, "commondir"])) {
    Some(path) =>
      if path.has_prefix("/") {
        path
      } else {
        @platform.join([git_dir, path])
      }
    None => git_dir
  }
  match read_trimmed(@platform.join([common, ref_name])) {
    Some(sha) => if is_sha_like(sha) { Some(sha) } else { None }
    None =>
      match read_trimmed(@platform.join([common, "packed-refs"])) {
        Some(packed) => lookup_packed_ref(packed, ref_name)
        None => None
      }
  }
}

///|
/// 从 git 目录读出当前提交。
pub async fn git_sha_from_git_dir(git_dir : String) -> String? {
  match read_trimmed(@platform.join([git_dir, "HEAD"])) {
    None => None
    Some(head) =>
      match parse_git_head(head) {
        Some(GitHead::Detached(sha)) => Some(sha)
        Some(GitHead::Ref(ref_name)) => read_git_ref(git_dir, ref_name)
        None => None
      }
  }
}

///|
/// 在搜索根里找 `.git`，读出 `HEAD` 指向的提交，返回 `(sha, .git 路径)`。
pub async fn find_git_sha_in_worktree(roots : Array[String]) -> (String, String)? {
  for root in roots {
    let entry = @platform.join([root, ".git"])
    if !@fs.exists(entry) {
      continue
    }
    match resolve_git_dir(entry) {
      Some(git_dir) =>
        match git_sha_from_git_dir(git_dir) {
          Some(sha) => return Some((sha, entry))
          None => ()
        }
      None => ()
    }
  }
  None
}

///|
/// 汇总版本信息。`exe_dir` / `cwd` 显式传入是为了能在测试里造目录验证。
pub async fn resolve_version_info(
  exe_dir : String?,
  cwd : String?,
  channel~ : String = "stable",
) -> VersionInfo {
  let roots = search_roots(exe_dir, cwd)
  let (version, version_source) = match find_version_file(roots) {
    Some((text, path)) => (text, path)
    None => ("unknown", "unknown")
  }
  // GIT_SHA 先看 VERSION 同目录（发行包根），再看各搜索根，最后读工作树的 .git。
  let sha_roots : Array[String] = []
  if version_source != "unknown" {
    sha_roots.push(parent_dir(version_source))
  }
  for root in roots {
    sha_roots.push(root)
  }
  let from_file = match find_first_file(sha_roots, ["GIT_SHA"]) {
    Some(path) =>
      match read_trimmed(path) {
        Some(sha) => Some((sha, path))
        None => None
      }
    None => None
  }
  let sha = match from_file {
    Some(found) => found
    None =>
      match find_git_sha_in_worktree(roots) {
        Some(found) => found
        None => ("unknown", "unknown")
      }
  }
  VersionInfo::{
    version,
    version_source,
    git_sha: sha.0,
    git_sha_source: sha.1,
    channel,
  }
}

///|
/// 当前进程的可执行文件所在目录。
///
/// 优先 `/proc/self/exe`（经 PATH 启动时 `argv[0]` 里没有路径）；失败时退回
/// `argv[0]` 相对当前目录解析。
pub async fn current_exe_dir() -> String? {
  let from_proc = @fs.realpath("/proc/self/exe") catch { _ => "" }
  if from_proc != "" {
    return Some(parent_dir(from_proc))
  }
  let args = @env.args()
  if args.length() == 0 {
    return None
  }
  let argv0 = args[0]
  if !argv0.contains("/") {
    return None
  }
  if argv0.has_prefix("/") {
    Some(parent_dir(argv0))
  } else {
    let cwd = @env.current_dir().unwrap_or(".")
    Some(parent_dir(@platform.join([cwd, argv0])))
  }
}

///|
/// 当前进程的真实版本信息。
pub async fn current_version_info() -> VersionInfo {
  let channel = match @env.get_env_var("YANXIN_CHANNEL") {
    Some(value) => {
      let trimmed = trim_ws(value)
      if trimmed == "" {
        "stable"
      } else {
        trimmed
      }
    }
    None => "stable"
  }
  resolve_version_info(current_exe_dir(), @env.current_dir(), channel~)
}

///|
/// `yanxin version` 的单行摘要，例如 `0.1.0 (6c013423d727, stable)`。
pub fn version_summary(info : VersionInfo) -> String {
  let sha = if info.git_sha.length() > 12 {
    info.git_sha.substring(end=12)
  } else {
    info.git_sha
  }
  "\{info.version} (\{sha}, \{info.channel})"
}
