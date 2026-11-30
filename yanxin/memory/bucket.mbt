///|
/// 记忆桶的隔离范围。
///
/// - `Agent`：Agent 级统一记忆（私聊 / 世界共享），`scope_id` 为空。
/// - `Group`：群级独立记忆，`scope_id` 是群号。
/// - `World`：世界记忆，`scope_id` 是 world id。
pub(all) enum Scope {
  Agent
  Group
  World
}

///|
pub fn Scope::to_string(self : Scope) -> String {
  match self {
    Agent => "agent"
    Group => "group"
    World => "world"
  }
}

///|
pub fn Scope::from_string(value : String) -> Scope raise BucketError {
  match value {
    "agent" => Agent
    "group" => Group
    "world" => World
    _ => raise bucket_error("未知记忆范围：\{value}")
  }
}

///|
/// 记忆桶错误。
pub(all) suberror BucketError {
  BucketError(message~ : String)
}

///|
fn bucket_error(message : String) -> BucketError {
  BucketError::BucketError(message~)
}

///|
/// 转义 SQL 字符串字面量里的单引号。
fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 一个记忆桶：`(agent_id, scope, scope_id)` 唯一。
///
/// 隔离原则（对应 spec 两层模型）：
/// - 同一 Agent 的私聊 / 世界记忆共用一个 `Agent` 桶；
/// - 每个群一个 `Group` 桶，**不跨群合并**；
/// - 世界可以有独立 `World` 桶。
pub struct Bucket {
  id : String
  agent_id : String
  scope : Scope
  scope_id : String
}

///|
pub fn Bucket::id(self : Bucket) -> String {
  self.id
}

///|
pub fn Bucket::agent_id(self : Bucket) -> String {
  self.agent_id
}

///|
pub fn Bucket::scope(self : Bucket) -> Scope {
  self.scope
}

///|
pub fn Bucket::scope_id(self : Bucket) -> String {
  self.scope_id
}

///|
/// 查桶；不存在返回 `None`。
pub fn Bucket::find(
  db : @storage.Db,
  agent_id : String,
  scope : Scope,
  scope_id : String,
) -> Bucket? raise BucketError {
  let sql = "SELECT id, agent_id, scope, scope_id FROM memory_buckets" +
    " WHERE agent_id = '" +
    escape_sql(agent_id) +
    "' AND scope = '" +
    scope.to_string() +
    "' AND scope_id = '" +
    escape_sql(scope_id) +
    "' LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise bucket_error("查询记忆桶失败：\{message}")
    _ => raise bucket_error("查询记忆桶失败")
  }
  match row {
    Some(value) => {
      let parsed = Scope::from_string(value.get_text(2)) catch {
        _ => raise bucket_error("记忆桶范围损坏：\{value.get_text(2)}")
      }
      Some({
        id: value.get_text(0),
        agent_id: value.get_text(1),
        scope: parsed,
        scope_id: value.get_text(3),
      })
    }
    None => None
  }
}

///|
/// 打开桶（存在则复用，不存在则创建）。
pub fn Bucket::get_or_create(
  db : @storage.Db,
  agent_id : String,
  scope : Scope,
  scope_id : String,
) -> Bucket raise BucketError {
  guard scope is Agent || scope_id != "" else {
    raise bucket_error("group / world 桶必须提供 scope_id")
  }
  match Bucket::find(db, agent_id, scope, scope_id) {
    Some(bucket) => bucket
    None => {
      let now = @env.now()
      let id = "bucket-" +
        scope.to_string() +
        "-" +
        escape_sql(agent_id) +
        "-" +
        escape_sql(scope_id) +
        "-" +
        now.to_string()
      let sql = "INSERT INTO memory_buckets (id, agent_id, scope, scope_id, created_at)" +
        " VALUES ('" +
        escape_sql(id) +
        "', '" +
        escape_sql(agent_id) +
        "', '" +
        scope.to_string() +
        "', '" +
        escape_sql(scope_id) +
        "', " +
        now.to_string() +
        ")"
      db.exec(sql) catch {
        @storage.SqliteError::SqliteError(message~) =>
          raise bucket_error("创建记忆桶失败：\{message}")
        _ => raise bucket_error("创建记忆桶失败")
      }
      { id, agent_id, scope, scope_id, }
    }
  }
}
