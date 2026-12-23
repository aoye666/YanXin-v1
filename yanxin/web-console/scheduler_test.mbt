///|
/// 假模型上游：一次非流式回复「我是小研呀」（调度走 run_once，非流式）。
///
/// 只接受 1 条连接：测试只触发一次任务，多等的 accept 会在 task group 退出时
/// 挂住（MoonBit 的 accept() 不是可取消点），导致整包测试偶发卡死。
async fn scheduler_test_upstream(server : @socket.TcpServer) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => {
      sc.close()
      return
    }
  }
  let body =
    #|{"choices":[{"message":{"content":"我是小研呀"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":3}}
  sc.write(@utf8.encode(body)) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
}

///|
async test "调度：到点任务按 payload 跑一轮 Agent，并记录 fired" {
  let db_path = "/tmp/yanxin-console2-sched-\{@env.now()}.db"
  let db = @storage.Db::open(db_path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
    @memory.memory_migration(),
    @scheduler.scheduler_migration(),
    @scheduler.scheduler_runs_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let dir = @fs.tmpdir(prefix="yanxin-console2-sched-dir-") catch {
    _ => fail("建临时目录失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => scheduler_test_upstream(upstream))
    @async.sleep(80)
    ignore(@agent-engine.Agent::create(db, dir, "yanzhi", "研心"))
    ignore(
      @web-console.save_provider(
        dir,
        "p1",
        "http://127.0.0.1:\{port}/v1",
        "",
        "m1",
        api_key="k",
      ),
    )
    @async.sleep(50)
    let job = @scheduler.Job::new(
      "job-1",
      "每日问候",
      @scheduler.JobKind::Interval,
      "60",
      payload="{\"agent_id\":\"yanzhi\",\"prompt\":\"早上好\"}",
      next_fire_at=Some(@env.now().to_double() - 1000.0),
    )
    app.scheduler.save(job) catch { _ => fail("保存任务失败") }
    // 和 serve 里一样：调度循环挂在 task group 上，组退出时被取消。
    group.spawn_bg(no_wait=true, () => {
      @web-console.start_scheduler(app, poll_interval_ms=30) catch { _ => () }
    })
    let mut hit = 0L
    // 并行跑整包时启动变慢，给 6 秒窗口（120 × 50ms）。
    for _i = 0; _i < 120; _i = _i + 1 {
      @async.sleep(50)
      let counted = db.query_int(
        "SELECT COUNT(*) FROM messages WHERE content LIKE '%我是小研%'",
      ) catch {
        _ => None
      }
      hit = match counted {
        Some(value) => value
        None => 0L
      }
      if hit > 0L {
        break
      }
    }
    assert_true(hit > 0L)
    // 消息先落 messages、调度记录随后由同一个 tick 轮收尾写入；
    // 并行跑整包时启动更慢，用「等到记录落库」的轮询替代固定 sleep，
    // 避免消息与调度记录的先后竞争导致偶发失败。
    let mut recorded = 0L
    for _j = 0; _j < 40; _j = _j + 1 {
      @async.sleep(50)
      let counted = db.query_int(
        "SELECT COUNT(*) FROM scheduled_job_runs WHERE job_id = 'job-1' AND status = 'fired'",
      ) catch {
        _ => None
      }
      recorded = match counted {
        Some(value) => value
        None => 0L
      }
      if recorded > 0L {
        break
      }
    }
    assert_true(recorded > 0L)
  })
  // payload 没有约定 agent_id/prompt：只记录，不跑 Agent（不新建会话）。
  let before = db.query_int("SELECT COUNT(*) FROM sessions") catch {
    _ => None
  }
  let bare = @scheduler.Job::new(
    "job-2",
    "空任务",
    @scheduler.JobKind::Interval,
    "60",
  )
  @web-console.fire_scheduled_job(app, bare) catch {
    _ => fail("空 payload 不应失败")
  }
  let after = db.query_int("SELECT COUNT(*) FROM sessions") catch {
    _ => None
  }
  assert_eq(before, after)
  db.close()
  @fs.rmdir(dir, recursive=true) catch { _ => () }
  @fs.remove(db_path) catch { _ => () }
  @fs.remove(db_path + "-wal") catch { _ => () }
  @fs.remove(db_path + "-shm") catch { _ => () }
}
