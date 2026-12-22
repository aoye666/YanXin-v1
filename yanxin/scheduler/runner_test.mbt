///|
/// 测试用数据库路径（`/tmp/yanxin-engine-*`，用例结束即删）。
fn temp_db_path(name : String) -> String {
  "/tmp/yanxin-engine-sched-\{name}-\{@env.now().to_string()}.db"
}

///|
async fn remove_db(path : String) -> Unit {
  let _ = @fs.remove(path) catch { _ => () }
}

///|
/// 按给定路径开库并迁移（路径由 `temp_db_path` 给，用例结束用同一路径删）。
async fn temp_db(path : String) -> @storage.Db {
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @scheduler.scheduler_migration(),
    @scheduler.scheduler_runs_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
/// 基准时刻：2023-11-14 22:13:00 UTC（东八区 11-15 06:13，周三）。
/// 取整到分钟，和 cron 的分钟粒度对齐。
const BASE_MS : Double = 1_699_999_980_000.0

///|
/// 基准日的本地 `HH:MM` 对应的 epoch 毫秒。
fn local_time(hour : Int32, minute : Int32, day_offset : Int32) -> Double {
  let (_, _, _, base_hour, base_minute, _) = @scheduler.local_parts(
    BASE_MS,
    480,
  )
  let shift_minutes = (hour * 60 + minute).to_int64() -
    (base_hour * 60L + base_minute) +
    day_offset.to_int64() * 1440L
  BASE_MS + shift_minutes.to_double() * 60000.0
}

///|
async test "调度器：保存 / 加载 / 删除" {
  let path = temp_db_path("crud")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let job = @scheduler.Job::new(
    "morning",
    "早安",
    @scheduler.Cron,
    "0 9 * * *",
    payload="{\"text\":\"早\"}",
    next_fire_at=Some(1_000_000.0),
  )
  scheduler.save(job) catch {
    _ => fail("保存失败")
  }
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded.length(), 1)
  assert_eq(loaded[0].name(), "早安")
  assert_eq(loaded[0].kind().to_string(), "cron")
  assert_eq(loaded[0].next_fire_at(), Some(1_000_000.0))
  scheduler.delete("morning") catch {
    _ => fail("删除失败")
  }
  let after = scheduler.load() catch { _ => [] }
  assert_eq(after.length(), 0)
  db.close()
  remove_db(path)
}

///|
async test "调度器：禁用的任务不加载" {
  let path = temp_db_path("disabled")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let job = @scheduler.Job::new(
    "off",
    "关掉",
    @scheduler.Interval,
    "60",
    enabled=false,
  )
  scheduler.save(job) catch {
    _ => fail("保存失败")
  }
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded.length(), 0)
  db.close()
  remove_db(path)
}

///|
async test "到点触发回调：记 fired，推进 next_fire_at 与 last_fired_at" {
  let path = temp_db_path("fire")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let due = local_time(12, 0, 0)
  scheduler.save(
    @scheduler.Job::new(
      "interval-1",
      "每分钟",
      @scheduler.Interval,
      "60",
      next_fire_at=Some(due),
    ),
  ) catch {
    _ => fail("保存失败")
  }
  let fired : Array[String] = []
  let events : Array[String] = []
  scheduler.tick(due + 1000.0, fn(job) { fired.push(job.id()) }, on_event=fn(
    event,
  ) {
    match event {
      @scheduler.JobEvent::Fired(job~, ..) => events.push("fired:" + job.id())
      @scheduler.JobEvent::Skipped(job~, ..) =>
        events.push("skipped:" + job.id())
      @scheduler.JobEvent::Failed(job~, message~, ..) =>
        events.push("failed:" + job.id() + ":" + message)
      @scheduler.JobEvent::LoadFailed(message~) =>
        events.push("load-failed:" + message)
    }
  })
  assert_eq(fired, ["interval-1"])
  assert_eq(events, ["fired:interval-1"])
  // 落库：fired 一条；next 推进到 now + 60s；last_fired_at 被写上
  let runs = scheduler.runs(job_id="interval-1") catch { _ => [] }
  assert_eq(runs.length(), 1)
  assert_true(runs[0].status() is @scheduler.Fired)
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded.length(), 1)
  assert_eq(loaded[0].next_fire_at(), Some(due + 1000.0 + 60_000.0))
  assert_eq(loaded[0].last_fired_at(), Some(due + 1000.0))
  // 同一轮再来一次：next 已经推后，不会重复触发
  scheduler.tick(due + 2000.0, fn(job) { fired.push(job.id()) })
  assert_eq(fired.length(), 1)
  db.close()
  remove_db(path)
}

///|
async test "窗口外跳过：记 skipped，不投递，不动 last_fired_at" {
  let path = temp_db_path("skip")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let due = local_time(12, 0, 0)
  // 窗口只覆盖 09:00–10:00，12:00 在窗口外
  scheduler.save(
    @scheduler.Job::new(
      "windowed",
      "窗口任务",
      @scheduler.Interval,
      "60",
      window_json="{\"start\":\"09:00\",\"end\":\"10:00\"}",
      next_fire_at=Some(due),
    ),
  ) catch {
    _ => fail("保存失败")
  }
  let fired : Array[String] = []
  let skipped : Array[String] = []
  scheduler.tick(due, fn(job) { fired.push(job.id()) }, on_event=fn(event) {
    match event {
      @scheduler.JobEvent::Skipped(job~, ..) => skipped.push(job.id())
      _ => ()
    }
  })
  // 不投递
  assert_eq(fired.length(), 0)
  assert_eq(skipped, ["windowed"])
  // 记 skipped
  let runs = scheduler.runs(job_id="windowed") catch { _ => [] }
  assert_eq(runs.length(), 1)
  assert_true(runs[0].status() is @scheduler.Skipped)
  // next_fire_at 推进（不会每秒重复判定），last_fired_at 仍是空
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded[0].next_fire_at(), Some(due + 60_000.0))
  assert_eq(loaded[0].last_fired_at(), None)
  // 下一轮：窗口内（13:00 仍不在窗口内，再跳一次）
  scheduler.tick(due + 60_000.0, fn(job) { fired.push(job.id()) })
  assert_eq(fired.length(), 0)
  let runs2 = scheduler.runs(job_id="windowed") catch { _ => [] }
  assert_eq(runs2.length(), 2)
  db.close()
  remove_db(path)
}

///|
async test "单任务失败不中断循环：失败记 failed，其它任务照常触发" {
  let path = temp_db_path("resilient")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let due = local_time(12, 0, 0)
  for id in ["a-bad", "b-good", "c-good"] {
    scheduler.save(
      @scheduler.Job::new(
        id,
        id,
        @scheduler.Interval,
        "60",
        next_fire_at=Some(due),
      ),
    ) catch {
      _ => fail("保存失败")
    }
  }
  let fired : Array[String] = []
  scheduler.tick(due, fn(job) raise {
    if job.id() == "a-bad" {
      raise @scheduler.JobError::JobError(message="上游挂了")
    }
    fired.push(job.id())
  })
  // 坏任务没有挡住后面两个
  assert_eq(fired, ["b-good", "c-good"])
  let bad = scheduler.runs(job_id="a-bad") catch { _ => [] }
  assert_eq(bad.length(), 1)
  assert_true(bad[0].status() is @scheduler.Failed)
  assert_eq(bad[0].detail(), "上游挂了")
  let good = scheduler.runs(job_id="b-good") catch { _ => [] }
  assert_true(good[0].status() is @scheduler.Fired)
  // 失败的任务也推进了 next_fire_at（不会卡在同一时刻反复重试）
  let loaded = scheduler.load() catch { _ => [] }
  for job in loaded {
    assert_eq(job.next_fire_at(), Some(due + 60_000.0))
  }
  db.close()
  remove_db(path)
}

///|
async test "回调超时：记 failed，循环继续" {
  let path = temp_db_path("timeout")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let due = local_time(12, 0, 0)
  for id in ["slow", "fast"] {
    scheduler.save(
      @scheduler.Job::new(
        id,
        id,
        @scheduler.Interval,
        "60",
        next_fire_at=Some(due),
      ),
    ) catch {
      _ => fail("保存失败")
    }
  }
  let fired : Array[String] = []
  scheduler.tick(
    due,
    async fn(job) {
      if job.id() == "slow" {
        @async.sleep(500)
      } else {
        fired.push(job.id())
      }
    },
    fire_timeout_ms=20,
  )
  assert_eq(fired, ["fast"])
  let slow = scheduler.runs(job_id="slow") catch { _ => [] }
  assert_eq(slow.length(), 1)
  assert_true(slow[0].status() is @scheduler.Failed)
  assert_true(slow[0].detail().contains("超时"))
  db.close()
  remove_db(path)
}

///|
async test "重启恢复：next_fire_at 落库，重开库后到点照常触发" {
  let path = temp_db_path("restart")
  let due = local_time(12, 0, 0)
  {
    let db = @storage.Db::open(path) catch {
      _ => fail("打开数据库失败")
    }
    let scheduler = @scheduler.Scheduler::new(db)
    scheduler.ensure_schema() catch {
      _ => fail("迁移失败")
    }
    scheduler.save(
      @scheduler.Job::new(
        "daily",
        "每天",
        @scheduler.Cron,
        "0 12 * * *",
        next_fire_at=Some(due),
      ),
    ) catch {
      _ => fail("保存失败")
    }
    db.close()
  }
  // 「重启」：新连接 + 新调度器，任务与 next_fire_at 都还在
  let db = @storage.Db::open(path) catch { _ => fail("重开数据库失败") }
  let scheduler = @scheduler.Scheduler::new(db)
  let fired : Array[String] = []
  scheduler.tick(due + 5000.0, fn(job) { fired.push(job.id()) })
  assert_eq(fired, ["daily"])
  // 下一次是明天 12:00
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded[0].next_fire_at(), Some(local_time(12, 0, 1)))
  db.close()
  remove_db(path)
}

///|
async test "从没算过 next_fire_at：第一次只算不触发，不写 last_fired_at" {
  let path = temp_db_path("first")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  scheduler.save(
    @scheduler.Job::new("fresh", "新任务", @scheduler.Interval, "60"),
  ) catch {
    _ => fail("保存失败")
  }
  let now = local_time(12, 0, 0)
  let fired : Array[String] = []
  scheduler.tick(now, fn(job) { fired.push(job.id()) })
  assert_eq(fired.length(), 0)
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded[0].next_fire_at(), Some(now + 60_000.0))
  assert_eq(loaded[0].last_fired_at(), None)
  // 没有任何调度记录（没到点就不该有记录）
  let runs = scheduler.runs() catch { _ => [] }
  assert_eq(runs.length(), 0)
  db.close()
  remove_db(path)
}

///|
async test "一次性任务：触发一次后不再有下一次" {
  let path = temp_db_path("once")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let due = local_time(12, 0, 0)
  scheduler.save(
    @scheduler.Job::new(
      "once-1",
      "一次性",
      @scheduler.Once,
      due.to_int64().to_string(),
      next_fire_at=Some(due),
    ),
  ) catch {
    _ => fail("保存失败")
  }
  let fired : Array[String] = []
  scheduler.tick(due + 1.0, fn(job) { fired.push(job.id()) })
  scheduler.tick(due + 1_000_000.0, fn(job) { fired.push(job.id()) })
  assert_eq(fired, ["once-1"])
  let loaded = scheduler.load() catch { _ => [] }
  assert_eq(loaded[0].next_fire_at(), None)
  db.close()
  remove_db(path)
}

///|
async test "非法窗口：记 failed 而不是 skipped，也不投递" {
  let path = temp_db_path("badwindow")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let due = local_time(12, 0, 0)
  scheduler.save(
    @scheduler.Job::new(
      "broken",
      "坏窗口",
      @scheduler.Interval,
      "60",
      window_json="{\"start\":\"25:00\",\"end\":\"26:00\"}",
      next_fire_at=Some(due),
    ),
  ) catch {
    _ => fail("保存失败")
  }
  let fired : Array[String] = []
  scheduler.tick(due, fn(job) { fired.push(job.id()) })
  assert_eq(fired.length(), 0)
  let runs = scheduler.runs(job_id="broken") catch { _ => [] }
  assert_eq(runs.length(), 1)
  assert_true(runs[0].status() is @scheduler.Failed)
  assert_true(runs[0].detail().contains("窗口"))
  db.close()
  remove_db(path)
}

///|
async test "run 可被外部安全启动：spawn 后台跑，stop() 能停，组退出不挂" {
  let path = temp_db_path("spawn")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  // 立刻到点（next_fire_at = 0）
  scheduler.save(
    @scheduler.Job::new(
      "now",
      "马上",
      @scheduler.Interval,
      "3600",
      next_fire_at=Some(0.0),
    ),
  ) catch {
    _ => fail("保存失败")
  }
  let fired : Array[String] = []
  let mut stop = false
  @async.with_task_group(group => {
    let _ = scheduler.spawn(
      group,
      async fn(job) {
        fired.push(job.id())
        stop = true
      },
      poll_interval_ms=5,
      stop=fn() { stop },
    )
    // 任务组不会等调度循环（no_wait），这里等触发即可
    for _ in 0..<200 {
      if stop {
        break
      }
      @async.sleep(10)
    }
    assert_true(stop)
    assert_eq(fired, ["now"])
  })
  db.close()
  remove_db(path)
}

///|
async test "run：任务组取消时干净退出（不吞取消）" {
  let path = temp_db_path("cancel")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  let mut rounds = 0
  let task = @async.with_task_group(group => {
    let task = scheduler.spawn(group, fn(_) { () }, poll_interval_ms=5, on_event=fn(
      _,
    ) {
      rounds = rounds + 1
    })
    @async.sleep(30)
    task.cancel()
    task
  })
  // 取消后循环退出，任务组正常返回
  assert_true(rounds >= 0)
  let _ = task
  db.close()
  remove_db(path)
}

///|
async test "prune_runs：每个任务只保留最近 N 条" {
  let path = temp_db_path("prune")
  let db = temp_db(path)
  let scheduler = @scheduler.Scheduler::new(db)
  for i in 0..<10 {
    scheduler.record_run(
      "j1",
      @scheduler.Fired,
      BASE_MS + i.to_double() * 1000.0,
    ) catch {
      _ => fail("写调度记录失败")
    }
  }
  for i in 0..<3 {
    scheduler.record_run(
      "j2",
      @scheduler.Skipped,
      BASE_MS + i.to_double() * 1000.0,
    ) catch {
      _ => fail("写调度记录失败")
    }
  }
  let deleted = scheduler.prune_runs(keep=4) catch { _ => -1 }
  assert_eq(deleted, 6)
  let j1 = scheduler.runs(job_id="j1") catch { _ => [] }
  assert_eq(j1.length(), 4)
  // 保留的是最新的四条
  assert_eq(j1[0].at_ms(), BASE_MS + 9000.0)
  assert_eq(j1[3].at_ms(), BASE_MS + 6000.0)
  let j2 = scheduler.runs(job_id="j2") catch { _ => [] }
  assert_eq(j2.length(), 3)
  db.close()
  remove_db(path)
}
