///|
/// 一条 usage 记录（不含正文）。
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
