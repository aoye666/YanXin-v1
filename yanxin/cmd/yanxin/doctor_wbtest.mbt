///|
async test "ipc_socket_report：无 socket 正常，陈旧 socket 报 ok=false" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-ipc-")
  let run = root + "/run"
  @fs.mkdir(run, recursive=true, allow_exist=true)
  let empty = ipc_socket_report(run).stringify()
  assert_true(empty.contains("\"run_dir\":\"" + run + "\""))
  assert_true(empty.contains("\"sockets\":[]"))
  assert_true(empty.contains("\"ok\":true"))
  let stale = run + "/stale.sock"
  @fs.write_file(stale, "not a socket")
  let report = ipc_socket_report(run).stringify()
  assert_true(report.contains("\"path\":\"" + stale + "\""))
  assert_true(report.contains("\"ok\":false"))
  assert_false(report.contains("\"ok\":true"))
  @fs.rmdir(root, recursive=true)
}

///|
async test "ipc_socket_report：可连接的 socket 报 ok=true" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-ipc-")
  let run = root + "/run"
  @fs.mkdir(run, recursive=true, allow_exist=true)
  let path = run + "/live.sock"
  let server = @ipc.UdsServer::bind(path) catch {
    _ => fail("绑定 UDS 失败")
  }
  let report = ipc_socket_report(run).stringify()
  assert_true(report.contains("\"path\":\"" + path + "\""))
  assert_true(report.contains("\"ok\":true"))
  server.close()
  @fs.rmdir(root, recursive=true)
}

///|
test "service_argv_matches：按 cmd 基名与 args 精确匹配" {
  let spec = @process.ServiceSpec::new(
    "core",
    "/usr/local/bin/yanxin-core",
    args=["--data-dir", "/var/lib/yanxin"],
  )
  assert_true(
    service_argv_matches(spec, [
      "/usr/local/bin/yanxin-core",
      "--data-dir",
      "/var/lib/yanxin",
    ]),
  )
  assert_true(
    service_argv_matches(spec, ["yanxin-core", "--data-dir", "/var/lib/yanxin"]),
  )
  assert_false(
    service_argv_matches(spec, [
      "/usr/local/bin/yanxin-core",
      "--data-dir",
      "/other",
    ]),
  )
  assert_false(
    service_argv_matches(spec, [
      "/usr/local/bin/other",
      "--data-dir",
      "/var/lib/yanxin",
    ]),
  )
  assert_false(service_argv_matches(spec, ["/usr/local/bin/yanxin-core"]))
  assert_false(
    service_argv_matches(spec, [
      "/usr/local/bin/yanxin-core",
      "--data-dir",
      "/var/lib/yanxin",
      "extra",
    ]),
  )
}

///|
async test "find_executable：绝对路径、PATH 查找与缺失" {
  let (abs_ok, abs_path) = find_executable("/bin/sh")
  assert_true(abs_ok)
  assert_eq(abs_path, "/bin/sh")
  let (path_ok, path) = find_executable("sh")
  assert_true(path_ok)
  assert_true(path.has_suffix("/sh"))
  let (missing, missing_path) = find_executable("yanxin-ops2-definitely-missing")
  assert_false(missing)
  assert_eq(missing_path, "")
}

///|
async test "services_report：逐项 binary_found，运行态来自 /proc" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-services-")
  let config = root + "/config.yml"
  @fs.write_file(
    config,
    "services:\n  - name: shell-ops2\n    cmd: /bin/sh\n    args: [\"-c\", \"true\"]\n  - name: missing-ops2\n    cmd: /nonexistent/ops2-missing\n",
  )
  let specs = load_services(config)
  assert_eq(specs.length(), 2)
  let text = services_report(specs).stringify()
  assert_true(text.contains("\"configured\":2"))
  assert_true(text.contains("\"name\":\"shell-ops2\""))
  assert_true(text.contains("\"binary_found\":true"))
  assert_true(text.contains("\"name\":\"missing-ops2\""))
  assert_true(text.contains("\"binary_found\":false"))
  assert_true(text.contains("\"ok\":false"))
  assert_true(text.contains("\"running_source\":"))
  @fs.rmdir(root, recursive=true)
}

///|
/// Boundaries：所有数据路径限制在主进程 --data-dir 内，配置里写死路径也不会带出去。
async test "load_services：注入主进程 --data-dir 且不覆盖显式配置" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-datadir-")
  let config = root + "/config.yml"
  @fs.write_file(
    config,
    "services:\n  - name: injected\n    cmd: /bin/sh\n    args: [\"-c\", \"true\"]\n" +
    "  - name: explicit\n    cmd: /bin/sh\n    args: [\"--data-dir\", \"/tmp/custom\"]\n",
  )
  let specs = load_services(config, data_dir="/tmp/main-data")
  assert_eq(specs.length(), 2)
  assert_eq(specs[0].args(), ["-c", "true", "--data-dir", "/tmp/main-data"])
  assert_eq(specs[1].args(), ["--data-dir", "/tmp/custom"])
  @fs.rmdir(root, recursive=true)
}
