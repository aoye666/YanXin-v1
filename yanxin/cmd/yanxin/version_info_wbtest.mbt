///|
/// 断言 `text` 能解析成语义版本，且规范化后等于 `expected`。
fn check_semver(text : String, expected : String) -> Unit raise {
  match parse_semver(text) {
    Some(parsed) => assert_eq(parsed.to_string(), expected)
    None => fail("应当解析成功：\{text}")
  }
}

///|
test "parse_semver：1~3 段、v 前缀、预发布、CRLF" {
  check_semver("1.2.3", "1.2.3")
  check_semver("0.1.0\n", "0.1.0")
  check_semver("0.1.0\r\n", "0.1.0")
  check_semver("v1.2.3", "1.2.3")
  check_semver("1.2", "1.2.0")
  check_semver("7", "7.0.0")
  check_semver("1.2.3-alpha.1", "1.2.3-alpha.1")
  check_semver("1.2.3-rc.1+build.7", "1.2.3-rc.1")
  check_semver("  0.2.0-beta  ", "0.2.0-beta")
}

///|
test "parse_semver：非法输入返回 None" {
  assert_true(parse_semver("") is None)
  assert_true(parse_semver("   ") is None)
  assert_true(parse_semver("dev") is None)
  assert_true(parse_semver("1.2.3.4") is None)
  assert_true(parse_semver("1.2.x") is None)
  assert_true(parse_semver("1..3") is None)
  assert_true(parse_semver("-1.2.3") is None)
  assert_true(parse_semver("1.2.3-") is None)
  assert_true(parse_semver("1.2.3-a..b") is None)
  assert_true(parse_semver("1.2.3-a_b") is None)
}

///|
/// 断言 `compare_semver(a, b)` 的符号符合预期。
fn check_order(a : String, b : String, expected : Int32) -> Unit raise {
  let left = match parse_semver(a) {
    Some(value) => value
    None => fail("应当解析成功：\{a}")
  }
  let right = match parse_semver(b) {
    Some(value) => value
    None => fail("应当解析成功：\{b}")
  }
  let actual = compare_semver(left, right)
  let sign = if actual < 0 { -1 } else if actual > 0 { 1 } else { 0 }
  assert_eq(sign, expected)
}

///|
test "compare_semver：按 semver 2.0.0 优先级" {
  check_order("1.0.0", "1.0.0", 0)
  check_order("2.0.0", "1.9.9", 1)
  check_order("1.9.9", "2.0.0", -1)
  check_order("1.2.0", "1.10.0", -1)
  check_order("1.0.1", "1.0.0", 1)
  // 预发布小于同版本正式版
  check_order("1.0.0-alpha", "1.0.0", -1)
  check_order("1.0.0", "1.0.0-alpha", 1)
  // 预发布之间：数字段按数值比，数字段小于字母段，前缀相同段数多者大
  check_order("1.0.0-alpha", "1.0.0-alpha.1", -1)
  check_order("1.0.0-alpha.1", "1.0.0-alpha.beta", -1)
  check_order("1.0.0-alpha.2", "1.0.0-alpha.10", -1)
  check_order("1.0.0-rc.1", "1.0.0-rc.1", 0)
  check_order("1.0.0-beta", "1.0.0-beta", 0)
  // build 元数据不参与比较
  check_order("1.0.0+a", "1.0.0+b", 0)
}

///|
test "parent_dir / ancestor_dirs" {
  assert_eq(parent_dir("/opt/yanxin/0.1.0/bin"), "/opt/yanxin/0.1.0")
  assert_eq(parent_dir("/opt"), "/")
  assert_eq(parent_dir("/"), "/")
  assert_eq(parent_dir("relative/dir"), "relative")
  assert_eq(parent_dir("bare"), ".")
  assert_eq(parent_dir("/opt/yanxin/"), "/opt")
  assert_eq(ancestor_dirs("/a/b/c", 8).join(","), "/a/b/c,/a/b,/a,/")
  assert_eq(ancestor_dirs("/a/b/c", 2).join(","), "/a/b/c,/a/b")
  assert_eq(ancestor_dirs("/", 8).join(","), "/")
}

///|
test "search_roots：可执行文件目录优先于当前目录，去重" {
  let roots = search_roots(Some("/opt/yanxin/current/bin"), Some("/home/me"))
  // `/` 在可执行文件那条链上已经出现过，不重复。
  assert_eq(
    roots.join(","),
    "/opt/yanxin/current/bin,/opt/yanxin/current,/opt/yanxin,/opt,/,/home/me,/home",
  )
  let merged = search_roots(Some("/repo/yanxin"), Some("/repo"))
  assert_eq(merged.join(","), "/repo/yanxin,/repo,/")
  assert_eq(search_roots(None, None).length(), 0)
}

///|
test "trim_ws 去掉 CRLF 与首尾空白" {
  assert_eq(trim_ws("0.1.0\r\n"), "0.1.0")
  assert_eq(trim_ws("  0.1.0  \n"), "0.1.0")
  assert_eq(trim_ws("\t\r\n"), "")
}

///|
test "is_sha_like" {
  assert_true(is_sha_like("6c013423d727"))
  assert_true(is_sha_like("6c013423d727aa11bb22cc33dd44ee55ff66778899"))
  assert_false(is_sha_like(""))
  assert_false(is_sha_like("6c0134"))
  assert_false(is_sha_like("zzzzzzzzzzzz"))
  assert_false(is_sha_like("6c013423d727\n"))
}

///|
test "parse_git_head" {
  assert_eq(
    parse_git_head("ref: refs/heads/main\n"),
    Some(GitHead::Ref("refs/heads/main")),
  )
  assert_eq(
    parse_git_head("6c013423d727aa11bb22cc33dd44ee55ff66778899\n"),
    Some(GitHead::Detached("6c013423d727aa11bb22cc33dd44ee55ff66778899")),
  )
  assert_true(parse_git_head("") is None)
  assert_true(parse_git_head("ref: \n") is None)
  assert_true(parse_git_head("garbage") is None)
}

///|
test "lookup_packed_ref" {
  let packed =
    #|# pack-refs with: peeled fully-peeled sorted
    #|6c013423d727aa11bb22cc33dd44ee55ff66778899 refs/heads/main
    #|^1122334455667788990011223344556677889900
    #|aabbccddeeff00112233445566778899aabbccdd refs/heads/feature
  assert_eq(
    lookup_packed_ref(packed, "refs/heads/feature"),
    Some("aabbccddeeff00112233445566778899aabbccdd"),
  )
  assert_eq(
    lookup_packed_ref(packed, "refs/heads/main"),
    Some("6c013423d727aa11bb22cc33dd44ee55ff66778899"),
  )
  assert_true(lookup_packed_ref(packed, "refs/heads/missing") is None)
  assert_true(lookup_packed_ref("", "refs/heads/main") is None)
}

///|
/// 造一个带 `VERSION` / `GIT_SHA` 的发行包布局，返回根目录。
async fn make_release_layout(version : String, sha : String) -> String {
  let root = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.mkdir(root + "/bin", recursive=true, allow_exist=true)
  @fs.write_file(root + "/VERSION", version)
  if sha != "" {
    @fs.write_file(root + "/GIT_SHA", sha)
  }
  root
}

///|
async test "resolve_version_info：发行包布局读 VERSION 与 GIT_SHA" {
  let root = make_release_layout("0.2.1\r\n", "abcdef0123456789abcdef0123456789abcdef01\n")
  let info = resolve_version_info(Some(root + "/bin"), Some(root))
  assert_eq(info.version, "0.2.1")
  assert_eq(info.version_source, root + "/VERSION")
  assert_eq(info.git_sha, "abcdef0123456789abcdef0123456789abcdef01")
  assert_eq(info.git_sha_source, root + "/GIT_SHA")
  assert_eq(info.channel, "stable")
  assert_eq(version_summary(info), "0.2.1 (abcdef012345, stable)")
  @fs.rmdir(root, recursive=true)
}

///|
async test "resolve_version_info：内容不合法的 VERSION 被跳过，继续往上找" {
  let parent = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.write_file(parent + "/VERSION", "0.3.0\n")
  let root = parent + "/pkg"
  @fs.mkdir(root + "/bin", recursive=true, allow_exist=true)
  @fs.write_file(root + "/VERSION", "not-a-version\n")
  let info = resolve_version_info(Some(root + "/bin"), None)
  assert_eq(info.version, "0.3.0")
  assert_eq(info.version_source, parent + "/VERSION")
  assert_eq(info.git_sha, "unknown")
  assert_eq(info.git_sha_source, "unknown")
  @fs.rmdir(parent, recursive=true)
}

///|
async test "resolve_version_info：仓库布局读 yanxin/VERSION 与 .git 的 ref" {
  let root = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.mkdir(root + "/yanxin", recursive=true, allow_exist=true)
  @fs.write_file(root + "/yanxin/VERSION", "0.1.0\n")
  @fs.mkdir(root + "/.git/refs/heads", recursive=true, allow_exist=true)
  @fs.write_file(root + "/.git/HEAD", "ref: refs/heads/main\n")
  @fs.write_file(
    root + "/.git/refs/heads/main",
    "6c013423d727aa11bb22cc33dd44ee55ff66778899\n",
  )
  // 在模块目录里跑（cwd = root/yanxin），靠向上找读到仓库根的 .git。
  let info = resolve_version_info(None, Some(root + "/yanxin"))
  assert_eq(info.version, "0.1.0")
  assert_eq(info.version_source, root + "/yanxin/VERSION")
  assert_eq(info.git_sha, "6c013423d727aa11bb22cc33dd44ee55ff66778899")
  assert_eq(info.git_sha_source, root + "/.git")
  @fs.rmdir(root, recursive=true)
}

///|
async test "resolve_version_info：detached HEAD" {
  let root = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.write_file(root + "/VERSION", "0.1.0\n")
  @fs.mkdir(root + "/.git", recursive=true, allow_exist=true)
  @fs.write_file(
    root + "/.git/HEAD",
    "1122334455667788990011223344556677889900\n",
  )
  let info = resolve_version_info(Some(root), None)
  assert_eq(info.git_sha, "1122334455667788990011223344556677889900")
  @fs.rmdir(root, recursive=true)
}

///|
async test "resolve_version_info：ref 只在 packed-refs 里" {
  let root = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.write_file(root + "/VERSION", "0.1.0\n")
  @fs.mkdir(root + "/.git", recursive=true, allow_exist=true)
  @fs.write_file(root + "/.git/HEAD", "ref: refs/heads/feature\n")
  @fs.write_file(
    root + "/.git/packed-refs",
    "# pack-refs with: peeled fully-peeled sorted\n" +
    "aabbccddeeff00112233445566778899aabbccdd refs/heads/feature\n",
  )
  let info = resolve_version_info(Some(root), None)
  assert_eq(info.git_sha, "aabbccddeeff00112233445566778899aabbccdd")
  @fs.rmdir(root, recursive=true)
}

///|
async test "resolve_version_info：worktree（.git 文件 + commondir）" {
  let root = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.write_file(root + "/VERSION", "0.1.0\n")
  let common = root + "/repo/.git"
  let worktree_git = common + "/worktrees/wt"
  @fs.mkdir(worktree_git, recursive=true, allow_exist=true)
  @fs.write_file(worktree_git + "/HEAD", "ref: refs/heads/wt-branch\n")
  @fs.write_file(worktree_git + "/commondir", "../..\n")
  @fs.mkdir(common + "/refs/heads", recursive=true, allow_exist=true)
  @fs.write_file(
    common + "/refs/heads/wt-branch",
    "99887766554433221100ffeeddccbbaa99887766\n",
  )
  let checkout = root + "/repo/wt"
  @fs.mkdir(checkout, recursive=true, allow_exist=true)
  @fs.write_file(checkout + "/.git", "gitdir: ../.git/worktrees/wt\n")
  let info = resolve_version_info(Some(checkout + "/bin"), None)
  assert_eq(info.git_sha, "99887766554433221100ffeeddccbbaa99887766")
  assert_eq(info.git_sha_source, checkout + "/.git")
  @fs.rmdir(root, recursive=true)
}

///|
async test "read_trimmed：探测路径的祖先是普通文件时不抛错" {
  let root = @fs.tmpdir(prefix="yanxin-ops-version-")
  @fs.write_file(root + "/VERSION", "0.4.0\n")
  @fs.mkdir(root + "/bin", recursive=true, allow_exist=true)
  // 发行包里 `bin/yanxin` 是二进制；探测 `bin/yanxin/VERSION` 会 ENOTDIR。
  @fs.write_file(root + "/bin/yanxin", "binary")
  let info = resolve_version_info(Some(root + "/bin"), None)
  assert_eq(info.version, "0.4.0")
  assert_eq(info.version_source, root + "/VERSION")
  @fs.rmdir(root, recursive=true)
}
