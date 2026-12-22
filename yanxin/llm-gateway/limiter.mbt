///|
/// 并发限制器（信号量语义）。
///
/// 不做令牌桶的「按速率发放」，而是限制**同时在途请求数**——
/// 个人服务规模下，这比 QPS 限速更贴近真实需求（上游 429 主要来自并发突增）。
///
/// 用法：
/// ```moonbit nocheck
/// let limiter = Limiter::new(4)
/// let permit = limiter.acquire()   // 拿不到会等待
/// // ... 调用上游 ...
/// permit.release()
/// ```
pub struct Limiter {
  max : Int32
  mut current : Int32
}

///|
pub fn Limiter::new(max_concurrency : Int32) -> Limiter {
  let limit = if max_concurrency < 1 { 1 } else { max_concurrency }
  { max: limit, current: 0, }
}

///|
/// 当前在途数量。
pub fn Limiter::current(self : Limiter) -> Int32 {
  self.current
}

///|
/// 并发上限。
pub fn Limiter::max(self : Limiter) -> Int32 {
  self.max
}

///|
/// 是否还有空位。
pub fn Limiter::has_capacity(self : Limiter) -> Bool {
  self.current < self.max
}

///|
/// 尝试占用一个并发位；成功返回 true。
pub fn Limiter::try_acquire(self : Limiter) -> Bool {
  if self.current >= self.max {
    return false
  }
  self.current = self.current + 1
  true
}

///|
/// 释放一个并发位（幂等，不会低于 0）。
pub fn Limiter::release(self : Limiter) -> Unit {
  if self.current > 0 {
    self.current = self.current - 1
  }
}

///|
/// 等待直到拿到并发位；`poll_ms` 控制轮询间隔。
///
/// 真实场景并发位多在毫秒级释放，轮询足够；
/// 不引入条件变量是为了避免跨 task group 的生命周期问题。
pub async fn Limiter::acquire(self : Limiter, poll_ms~ : Int32 = 10) -> Unit noraise {
  for ;; {
    if self.try_acquire() {
      return
    }
    @async.sleep(poll_ms)
  }
}
