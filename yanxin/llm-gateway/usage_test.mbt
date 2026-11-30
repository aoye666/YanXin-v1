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
