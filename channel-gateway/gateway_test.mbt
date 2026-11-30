///|
async test "gateway：连接失败按退避重试并降级" {
  let account = @channel-gateway.ChannelAccount::new(
    "acc-1",
    "milky",
    "agent-1",
    endpoint="ws://127.0.0.1:1",
  )
  let router = @channel-gateway.Router::new("agent-1")
  let events : Array[String] = []
  let gateway = @channel-gateway.Gateway::new(
    [account],
    router,
    async fn(event) { events.push(event.id) },
    backoff_base_ms=20,
    max_backoff_ms=50,
    max_attempts=1,
  )
  @async.with_task_group(group => {
    gateway.run(group)
    @async.sleep(1500)
  })
  assert_eq(gateway.status_of("acc-1"), "degraded")
  assert_eq(gateway.attempts_of("acc-1"), 1)
  assert_true(gateway.last_error_of("acc-1") != "")
}
