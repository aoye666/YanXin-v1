///|
async test "usage 写入与汇总" {
  let dir = @fs.tmpdir(prefix="yanxin-usage-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  @storage.migrate(db, [@llm-gateway.usage_migration()])
  let record : @llm-gateway.UsageRecord = {
    at_ms: 1000L,
    agent_id: "a1",
    task_id: "t1",
    provider: "main",
    model: "gpt-4o-mini",
    input_tokens: 10,
    output_tokens: 20,
    duration_ms: 120,
    status: "ok",
    error_code: "",
  }
  @llm-gateway.record_usage(db, record)
  @llm-gateway.record_usage(db, { ..record, input_tokens: 5, output_tokens: 7, })
  let (count, input, output) = @llm-gateway.summarize_usage(db)
  assert_eq(count, 2L)
  assert_eq(input, 15L)
  assert_eq(output, 27L)
  let (filtered_count, _, _) = @llm-gateway.summarize_usage(
    db,
    where_clause="WHERE model = 'gpt-4o-mini'",
  )
  assert_eq(filtered_count, 2L)
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
/// L9：按 Agent / 任务 / 模型 / 时间查询，失败率与平均延迟聚合，以及按维度分组。
async test "L9：usage 查询、失败率/延迟聚合与分组" {
  let dir = @fs.tmpdir(prefix="yanxin-core-usage-agg-")
  let db = @storage.Db::open(dir + "/agg.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [@llm-gateway.usage_migration()]) catch {
    _ => fail("迁移 usage 表失败")
  }
  let base : @llm-gateway.UsageRecord = {
    at_ms: 1_700_000_000_000L,
    agent_id: "a1",
    task_id: "t1",
    provider: "main",
    model: "gpt-4o",
    input_tokens: 10,
    output_tokens: 20,
    duration_ms: 100,
    status: "ok",
    error_code: "",
  }
  @llm-gateway.record_usage(db, base)
  @llm-gateway.record_usage(db, {
    ..base,
    at_ms: 1_700_000_060_000L,
    task_id: "t2",
    input_tokens: 5,
    output_tokens: 7,
    duration_ms: 300,
    status: "error",
    error_code: "UPSTREAM",
  })
  @llm-gateway.record_usage(db, {
    ..base,
    at_ms: 1_700_086_400_000L,
    agent_id: "a2",
    task_id: "t1",
    provider: "backup",
    model: "claude",
    input_tokens: 4,
    output_tokens: 6,
    duration_ms: 200,
  })
  let all = @llm-gateway.usage_summary(db, @llm-gateway.UsageQuery::new())
  assert_eq(all.requests, 3L)
  assert_eq(all.ok_requests, 2L)
  assert_eq(all.failed_requests, 1L)
  assert_eq(all.input_tokens, 19L)
  assert_eq(all.output_tokens, 33L)
  assert_eq(all.total_duration_ms, 600L)
  assert_true(all.failure_rate > 0.33 && all.failure_rate < 0.34)
  assert_true(all.avg_duration_ms > 199.9 && all.avg_duration_ms < 200.1)
  let by_agent_query = @llm-gateway.usage_summary(
    db,
    @llm-gateway.UsageQuery::new(agent_id="a1"),
  )
  assert_eq(by_agent_query.requests, 2L)
  assert_eq(by_agent_query.input_tokens, 15L)
  assert_eq(by_agent_query.output_tokens, 27L)
  assert_eq(by_agent_query.failed_requests, 1L)
  let by_task_query = @llm-gateway.usage_summary(
    db,
    @llm-gateway.UsageQuery::new(task_id="t1"),
  )
  assert_eq(by_task_query.requests, 2L)
  let by_model_query = @llm-gateway.usage_summary(
    db,
    @llm-gateway.UsageQuery::new(model="claude"),
  )
  assert_eq(by_model_query.requests, 1L)
  let by_time_query = @llm-gateway.usage_summary(
    db,
    @llm-gateway.UsageQuery::new(
      since_ms=Some(1_700_000_030_000L),
      until_ms=Some(1_700_100_000_000L),
    ),
  )
  assert_eq(by_time_query.requests, 2L)
  let groups = @llm-gateway.usage_by(
    db,
    "agent",
    @llm-gateway.UsageQuery::new(),
  )
  assert_eq(groups.length(), 2)
  assert_eq(groups[0].key, "a1")
  assert_eq(groups[0].requests, 2L)
  assert_true(groups[0].failure_rate > 0.49 && groups[0].failure_rate < 0.51)
  assert_eq(groups[1].key, "a2")
  assert_eq(groups[1].requests, 1L)
  let by_model = @llm-gateway.usage_by(
    db,
    "model",
    @llm-gateway.UsageQuery::new(),
  )
  assert_eq(by_model.length(), 2)
  assert_eq(by_model[0].key, "claude")
  assert_eq(by_model[1].key, "gpt-4o")
  let by_day = @llm-gateway.usage_by(
    db,
    "day",
    @llm-gateway.UsageQuery::new(),
  )
  assert_eq(by_day.length(), 2)
  assert_eq(by_day[0].key, "2023-11-14")
  assert_eq(by_day[1].key, "2023-11-15")
  let rejected = try {
    let _ = @llm-gateway.usage_by(
      db,
      "no_such_dimension",
      @llm-gateway.UsageQuery::new(),
    )
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(rejected, "rejected")
  db.close()
  @fs.rmdir(dir, recursive=true)
}
