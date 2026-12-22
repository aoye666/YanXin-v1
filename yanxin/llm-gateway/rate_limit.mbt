///|
/// 每 provider 的滑动窗口限流器（默认窗口 60s，即每分钟请求数上限）。
///
/// 与全局 `Limiter`（并发在途数）互补：这个限制的是单位时间内的请求量，
/// 对应 spec Success Criteria 6 的「每 provider 限流」。
pub struct RateLimiter {
  max_requests : Int32
  window_ms : Int32
  mut timestamps : Array[UInt64]
}

///|
pub fn RateLimiter::new(
  max_requests : Int32,
  window_ms~ : Int32 = 60000,
) -> RateLimiter {
  let window = if window_ms < 1 { 1 } else { window_ms }
  {
    max_requests: if max_requests < 0 { 0 } else { max_requests },
    window_ms: window,
    timestamps: [],
  }
}

///|
pub fn RateLimiter::max_requests(self : RateLimiter) -> Int32 {
  self.max_requests
}

///|
pub fn RateLimiter::window_ms(self : RateLimiter) -> Int32 {
  self.window_ms
}

///|
/// 当前窗口内已记录的请求数（诊断用）。
pub fn RateLimiter::inflight(self : RateLimiter) -> Int32 {
  self.timestamps.length()
}

///|
/// 尝试占用一个额度；成功返回 true。`max_requests == 0` 表示不限流。
pub fn RateLimiter::try_acquire(self : RateLimiter) -> Bool {
  if self.max_requests <= 0 {
    return true
  }
  let now = @env.now()
  let window = self.window_ms.to_uint64()
  let kept : Array[UInt64] = []
  for timestamp in self.timestamps {
    // 保留窗口内的记录；timestamp + window 不会溢出（epoch ms 量级）。
    if timestamp + window > now {
      kept.push(timestamp)
    }
  }
  self.timestamps = kept
  if self.timestamps.length() < self.max_requests {
    self.timestamps.push(now)
    true
  } else {
    false
  }
}

///|
/// 等到有额度再返回。窗口逐出后最多等 `window_ms`。
pub async fn RateLimiter::acquire(self : RateLimiter, poll_ms~ : Int32 = 25) -> Unit noraise {
  if self.max_requests <= 0 {
    return
  }
  for ;; {
    if self.try_acquire() {
      return
    }
    @async.sleep(poll_ms)
  }
}
