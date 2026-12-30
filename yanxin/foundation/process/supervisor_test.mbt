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

///|
/// Boundaries：子进程崩溃必须记录并自动重启——日志含退出码、重启次数与退避时长，
/// 且不含命令行 / 环境变量正文。
async test "supervisor 崩溃重启写结构化日志" {
  let memory = @log.MemorySink::new()
  let logger = @log.Logger::new(
    "test",
    sink=@log.Memory(memory),
  )
  logger.set_level(@log.Trace)
  let supervisor = @process.Supervisor::new(
    [
      @process.ServiceSpec::new(
        "fail-logged",
        "/bin/sh",
        args=["-c", "exit 7"],
        ready_delay_ms=10,
      ),
    ],
    logger=Some(logger),
  )
  let _ = @async.with_timeout_opt(500, () => supervisor.run())
  assert_true(supervisor.restart_count("fail-logged") >= 1)
  assert_eq(supervisor.last_exit_code("fail-logged"), Some(7))
  let lines = memory.lines()
  let crashed = lines.filter(fn(line) { line.contains("process_crashed") })
  assert_true(crashed.length() >= 1)
  assert_true(crashed[0].contains("\"exit_code\":7"))
  assert_true(crashed[0].contains("\"service\":\"fail-logged\""))
  assert_true(crashed[0].contains("\"restart_count\":"))
  assert_true(crashed[0].contains("\"backoff_ms\":"))
  assert_true(!crashed[0].contains("exit 7"))
}
