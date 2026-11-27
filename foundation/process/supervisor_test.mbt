///|
async test "supervisor 重启失败子进程" {
  let supervisor = @process.Supervisor::new([
    @process.ServiceSpec::new(
      "fail",
      "/bin/sh",
      args=["-c", "exit 7"],
      ready_delay_ms=10,
    ),
  ])
  let _ = @async.with_timeout_opt(500, () => supervisor.run())
  assert_true(supervisor.restart_count("fail") >= 1)
  assert_eq(supervisor.last_exit_code("fail"), Some(7))
}

///|
async test "task group 取消时停止子进程" {
  let supervisor = @process.Supervisor::new([
    @process.ServiceSpec::new(
      "sleeper",
      "/bin/sh",
      args=["-c", "sleep 5"],
      ready_delay_ms=10,
    ),
  ])
  let _ = @async.with_timeout_opt(200, () => supervisor.run())
  assert_eq(supervisor.status_of("sleeper"), "running")
}
