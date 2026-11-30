///|
test "limiter：并发位占用与释放" {
  let limiter = @llm-gateway.Limiter::new(2)
  assert_eq(limiter.max(), 2)
  assert_true(limiter.try_acquire())
  assert_true(limiter.try_acquire())
  assert_false(limiter.try_acquire())
  assert_eq(limiter.current(), 2)
  limiter.release()
  assert_eq(limiter.current(), 1)
  assert_true(limiter.has_capacity())
  // 释放不会低于 0
  limiter.release()
  limiter.release()
  assert_eq(limiter.current(), 0)
}

///|
test "limiter：非法上限归一为 1" {
  let limiter = @llm-gateway.Limiter::new(0)
  assert_eq(limiter.max(), 1)
  assert_true(limiter.try_acquire())
  assert_false(limiter.try_acquire())
}

///|
async test "limiter：acquire 会等待释放" {
  let limiter = @llm-gateway.Limiter::new(1)
  assert_true(limiter.try_acquire())
  let released : Array[Bool] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      @async.sleep(30)
      limiter.release()
      released.push(true)
    })
    limiter.acquire(poll_ms=5)
    assert_eq(limiter.current(), 1)
  })
  assert_eq(released.length(), 1)
}
