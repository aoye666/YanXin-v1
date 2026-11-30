///|
async fn temp_db(name : String) -> @storage.Db {
  let path = "/tmp/yanxin-sched-\{name}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@scheduler.scheduler_migration()]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
async test "调度器：保存 / 加载 / 删除" {
  let db = temp_db("crud")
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
}

///|
async test "调度器：禁用的任务不加载" {
  let db = temp_db("disabled")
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
}
