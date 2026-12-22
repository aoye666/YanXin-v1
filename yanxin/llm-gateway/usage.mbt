///|
/// 一条 usage 记录（不含正文）。
///
/// `status` 取值：`ok`（成功）/ `error`（上游或路由失败，`error_code` 记错误分类）/
/// `aborted`（流式中途客户端断开，`error_code` 记 `CLIENT_GONE`）。
pub(all) struct UsageRecord {
  at_ms : Int64
  agent_id : String
  task_id : String
  provider : String
  model : String
  input_tokens : Int32
  output_tokens : Int32
  duration_ms : Int32
  status : String
  error_code : String
}

///|
/// usage 表的迁移 SQL。
pub fn usage_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "create llm_usage",
    "CREATE TABLE llm_usage (" +
    "id INTEGER PRIMARY KEY AUTOINCREMENT," +
    "at_ms INTEGER NOT NULL," +
    "agent_id TEXT NOT NULL," +
    "task_id TEXT NOT NULL," +
    "provider TEXT NOT NULL," +
    "model TEXT NOT NULL," +
    "input_tokens INTEGER NOT NULL," +
    "output_tokens INTEGER NOT NULL," +
    "duration_ms INTEGER NOT NULL," +
    "status TEXT NOT NULL," +
    "error_code TEXT NOT NULL" +
    ")",
  )
}

///|
fn escape(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 写入一条 usage。
pub fn record_usage(
  db : @storage.Db,
  record : UsageRecord,
) -> Unit raise @storage.SqliteError {
  let sql = "INSERT INTO llm_usage (at_ms, agent_id, task_id, provider, model, input_tokens, output_tokens, duration_ms, status, error_code) VALUES (" +
    record.at_ms.to_string() +
    ", '" +
    escape(record.agent_id) +
    "', '" +
    escape(record.task_id) +
    "', '" +
    escape(record.provider) +
    "', '" +
    escape(record.model) +
    "', " +
    record.input_tokens.to_string() +
    ", " +
    record.output_tokens.to_string() +
    ", " +
    record.duration_ms.to_string() +
    ", '" +
    escape(record.status) +
    "', '" +
    escape(record.error_code) +
    "')"
  db.exec(sql)
}

///|
/// 调用结束时记一条 usage：发生时间取 `started_ms`，耗时按当前时间算。
///
/// `db` 为 None（没开统计库）或写入失败时静默跳过——usage 写不进去不该让请求失败。
/// 成功 / 失败 / 流式中断都走这里；`at_ms` 是请求开始时刻，`duration_ms` 是真实耗时。
pub fn record_usage_call(
  db : @storage.Db?,
  started_ms : UInt64,
  agent_id : String,
  task_id : String,
  provider : String,
  model : String,
  input_tokens : Int32,
  output_tokens : Int32,
  status : String,
  error_code : String,
) -> Unit {
  let handle = match db {
    Some(handle) => handle
    None => return
  }
  let finished = @env.now()
  let duration = if finished > started_ms {
    (finished - started_ms).to_int()
  } else {
    0
  }
  record_usage(handle, {
    at_ms: started_ms.reinterpret_as_int64(),
    agent_id,
    task_id,
    provider,
    model,
    input_tokens,
    output_tokens,
    duration_ms: duration,
    status,
    error_code,
  }) catch {
    _ => ()
  }
}

///|
/// 汇总：返回 (请求数, 输入 token, 输出 token)。
pub fn summarize_usage(
  db : @storage.Db,
  where_clause~ : String = "",
) -> (Int64, Int64, Int64) raise @storage.SqliteError {
  let sql = "SELECT COUNT(*), COALESCE(SUM(input_tokens),0), COALESCE(SUM(output_tokens),0) FROM llm_usage " +
    where_clause
  let mut count = 0L
  let mut input = 0L
  let mut output = 0L
  match db.query_row(sql) {
    Some(row) => {
      count = row.get_int(0)
      input = row.get_int(1)
      output = row.get_int(2)
    }
    None => ()
  }
  (count, input, output)
}

///|
/// usage 查询条件：按 Agent / 任务 / 模型 / provider / 时间范围过滤；
/// 空串 / None 表示不限制。
pub(all) struct UsageQuery {
  agent_id : String
  task_id : String
  model : String
  provider : String
  since_ms : Int64?
  until_ms : Int64?
}

///|
pub fn UsageQuery::new(
  agent_id~ : String = "",
  task_id~ : String = "",
  model~ : String = "",
  provider~ : String = "",
  since_ms~ : Int64? = None,
  until_ms~ : Int64? = None,
) -> UsageQuery {
  { agent_id, task_id, model, provider, since_ms, until_ms }
}

///|
/// 聚合结果：请求数、成功/失败数、token、总耗时、失败率、平均耗时。
pub(all) struct UsageSummary {
  requests : Int64
  ok_requests : Int64
  failed_requests : Int64
  input_tokens : Int64
  output_tokens : Int64
  total_duration_ms : Int64
  failure_rate : Double
  avg_duration_ms : Double
}

///|
/// 分组聚合的一行（`key` 是 group by 维度的取值）。
pub(all) struct UsageGroup {
  key : String
  requests : Int64
  ok_requests : Int64
  failed_requests : Int64
  input_tokens : Int64
  output_tokens : Int64
  total_duration_ms : Int64
  failure_rate : Double
  avg_duration_ms : Double
}

///|
fn usage_where_clause(query : UsageQuery) -> String {
  let parts : Array[String] = []
  if query.agent_id != "" {
    parts.push("agent_id = '" + escape(query.agent_id) + "'")
  }
  if query.task_id != "" {
    parts.push("task_id = '" + escape(query.task_id) + "'")
  }
  if query.model != "" {
    parts.push("model = '" + escape(query.model) + "'")
  }
  if query.provider != "" {
    parts.push("provider = '" + escape(query.provider) + "'")
  }
  match query.since_ms {
    Some(value) => parts.push("at_ms >= " + value.to_string())
    None => ()
  }
  match query.until_ms {
    Some(value) => parts.push("at_ms <= " + value.to_string())
    None => ()
  }
  if parts.length() == 0 {
    return ""
  }
  let out = StringBuilder()
  out.write_string("WHERE ")
  for index, part in parts {
    if index > 0 {
      out.write_string(" AND ")
    }
    out.write_string(part)
  }
  out.to_string()
}

///|
fn usage_rates(
  requests : Int64,
  failed : Int64,
  total_duration_ms : Int64,
) -> (Double, Double) {
  if requests <= 0L {
    return (0.0, 0.0)
  }
  (
    failed.to_double() / requests.to_double(),
    total_duration_ms.to_double() / requests.to_double(),
  )
}

///|
/// 按条件汇总 usage：请求数 / 成功失败 / token / 失败率 / 平均耗时。
pub fn usage_summary(
  db : @storage.Db,
  query : UsageQuery,
) -> UsageSummary raise @storage.SqliteError {
  let sql = "SELECT COUNT(*), " +
    "COALESCE(SUM(CASE WHEN status = 'ok' THEN 1 ELSE 0 END),0), " +
    "COALESCE(SUM(CASE WHEN status != 'ok' THEN 1 ELSE 0 END),0), " +
    "COALESCE(SUM(input_tokens),0), COALESCE(SUM(output_tokens),0), " +
    "COALESCE(SUM(duration_ms),0) FROM llm_usage " +
    usage_where_clause(query)
  let mut requests = 0L
  let mut ok_requests = 0L
  let mut failed_requests = 0L
  let mut input_tokens = 0L
  let mut output_tokens = 0L
  let mut total_duration_ms = 0L
  match db.query_row(sql) {
    Some(row) => {
      requests = row.get_int(0)
      ok_requests = row.get_int(1)
      failed_requests = row.get_int(2)
      input_tokens = row.get_int(3)
      output_tokens = row.get_int(4)
      total_duration_ms = row.get_int(5)
    }
    None => ()
  }
  let (failure_rate, avg_duration_ms) = usage_rates(
    requests, failed_requests, total_duration_ms,
  )
  {
    requests,
    ok_requests,
    failed_requests,
    input_tokens,
    output_tokens,
    total_duration_ms,
    failure_rate,
    avg_duration_ms,
  }
}

///|
/// 按维度分组聚合：`agent` / `task` / `model` / `provider` / `day`（UTC 天）。
/// 不支持的维度抛 `SqliteError`（带可读消息）。
pub fn usage_by(
  db : @storage.Db,
  dimension : String,
  query : UsageQuery,
) -> Array[UsageGroup] raise @storage.SqliteError {
  let expr = match dimension.trim().to_lower() {
    "agent" | "agent_id" => "agent_id"
    "task" | "task_id" => "task_id"
    "model" => "model"
    "provider" => "provider"
    "day" | "date" | "time" =>
      "strftime('%Y-%m-%d', at_ms / 1000, 'unixepoch')"
    _ =>
      raise @storage.sqlite_error(
        "不支持的 usage 聚合维度：\{dimension}（可用 agent/task/model/provider/day）",
      )
  }
  let sql = "SELECT " +
    expr +
    " AS k, COUNT(*), " +
    "COALESCE(SUM(CASE WHEN status = 'ok' THEN 1 ELSE 0 END),0), " +
    "COALESCE(SUM(CASE WHEN status != 'ok' THEN 1 ELSE 0 END),0), " +
    "COALESCE(SUM(input_tokens),0), COALESCE(SUM(output_tokens),0), " +
    "COALESCE(SUM(duration_ms),0) FROM llm_usage " +
    usage_where_clause(query) +
    " GROUP BY k ORDER BY k"
  let rows = db.query_rows(sql)
  let out : Array[UsageGroup] = []
  for row in rows {
    let requests = row.get_int(1)
    let ok_requests = row.get_int(2)
    let failed_requests = row.get_int(3)
    let input_tokens = row.get_int(4)
    let output_tokens = row.get_int(5)
    let total_duration_ms = row.get_int(6)
    let (failure_rate, avg_duration_ms) = usage_rates(
      requests, failed_requests, total_duration_ms,
    )
    out.push({
      key: row.get_text(0),
      requests,
      ok_requests,
      failed_requests,
      input_tokens,
      output_tokens,
      total_duration_ms,
      failure_rate,
      avg_duration_ms,
    })
  }
  out
}
