///|
test "退避：指数增长并在上限封顶" {
  assert_eq(@plugin-system.backoff_ms(500, 0, 30_000), 500)
  assert_eq(@plugin-system.backoff_ms(500, 1, 30_000), 1000)
  assert_eq(@plugin-system.backoff_ms(500, 2, 30_000), 2000)
  assert_eq(@plugin-system.backoff_ms(500, 3, 30_000), 4000)
  // 封顶
  assert_eq(@plugin-system.backoff_ms(500, 10, 30_000), 30_000)
}

///|
test "监督器：初始状态为 inactive" {
  let manifest = @plugin-system.parse_manifest(
    "{\"id\":\"a.b\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/x\"}}",
    "/tmp/p",
  ) catch {
    _ => fail("构造失败")
  }
  let supervisor = @plugin-system.PluginSupervisor::new(manifest)
  assert_eq(supervisor.state().to_string(), "inactive")
  assert_eq(supervisor.restarts(), 0)
  assert_eq(supervisor.last_error(), "")
}
