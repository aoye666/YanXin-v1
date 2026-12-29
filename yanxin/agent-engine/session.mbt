///|
/// 会话模型错误。
pub(all) suberror SessionError {
  SessionError(message~ : String)
}

///|
fn session_error(message : String) -> SessionError {
  SessionError::SessionError(message~)
}

///|
/// 转义 SQL 字符串字面量里的单引号。
fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 一个会话：Agent × 渠道 × 对端 × 模式。
///
/// 同一个 `(agent_id, channel, peer_id, mode)` 复用同一个会话，
/// 这样「同一个人在私聊里持续说话」不会每次新建会话。
pub struct Session {
  id : String
  agent_id : String
  channel : String
  peer_id : String
  mode : String
}

///|
pub fn Session::id(self : Session) -> String {
  self.id
}

///|
pub fn Session::agent_id(self : Session) -> String {
  self.agent_id
}

///|
pub fn Session::channel(self : Session) -> String {
  self.channel
}

///|
pub fn Session::peer_id(self : Session) -> String {
  self.peer_id
}

///|
pub fn Session::mode(self : Session) -> String {
  self.mode
}

///|
/// 按业务键查会话；不存在返回 `None`。
pub fn Session::find_by_peer(
  db : @storage.Db,
  agent_id : String,
  channel : String,
  peer_id : String,
  mode : String,
) -> Session? raise SessionError {
  let sql = "SELECT id, agent_id, channel, peer_id, mode FROM sessions" +
    " WHERE agent_id = '" +
    escape_sql(agent_id) +
    "'" +
    " AND channel = '" +
    escape_sql(channel) +
    "'" +
    " AND peer_id = '" +
    escape_sql(peer_id) +
    "'" +
    " AND mode = '" +
    escape_sql(mode) +
    "'" +
    " LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("查询会话失败：\{message}")
    _ => raise session_error("查询会话失败")
  }
  match row {
    Some(value) =>
      Some({
        id: value.get_text(0),
        agent_id: value.get_text(1),
        channel: value.get_text(2),
        peer_id: value.get_text(3),
        mode: value.get_text(4),
      })
    None => None
  }
}

///|
/// 打开会话（存在则复用，不存在则创建）。
pub fn Session::open(
  db : @storage.Db,
  agent_id : String,
  channel : String,
  peer_id : String,
  mode : String,
) -> Session raise SessionError {
  match Session::find_by_peer(db, agent_id, channel, peer_id, mode) {
    Some(session) => session
    None => {
      let now = @env.now()
      let id = "sess-" + now.to_string() + "-" + escape_sql(agent_id)
      let sql = "INSERT INTO sessions (id, agent_id, channel, peer_id, mode, created_at, updated_at)" +
        " VALUES ('" +
        escape_sql(id) +
        "', '" +
        escape_sql(agent_id) +
        "', '" +
        escape_sql(channel) +
        "', '" +
        escape_sql(peer_id) +
        "', '" +
        escape_sql(mode) +
        "', " +
        now.to_string() +
        ", " +
        now.to_string() +
        ")"
      db.exec(sql) catch {
        @storage.SqliteError::SqliteError(message~) =>
          raise session_error("创建会话失败：\{message}")
        _ => raise session_error("创建会话失败")
      }
      { id, agent_id, channel, peer_id, mode, }
    }
  }
}

///|
/// 会话内当前最大 `seq`；空会话返回 0。
fn max_seq(db : @storage.Db, session_id : String) -> Int32 raise SessionError {
  let sql = "SELECT COALESCE(MAX(seq), 0) FROM messages WHERE session_id = '" +
    escape_sql(session_id) +
    "'"
  let value = db.query_int(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("查询 seq 失败：\{message}")
    _ => raise session_error("查询 seq 失败")
  }
  match value {
    Some(seq) => seq.to_int()
    None => 0
  }
}

///|
/// 在**已开启的事务**里插入一条消息并返回 seq（不自行 begin/commit）。
fn append_in_tx(
  db : @storage.Db,
  session_id : String,
  message : Message,
) -> Int32 raise SessionError {
  let seq = max_seq(db, session_id) + 1
  let now = @env.now()
  let sql = "INSERT INTO messages" +
    " (session_id, seq, role, content, tool_calls_json, tool_results_json, tokens, created_at)" +
    " VALUES ('" +
    escape_sql(session_id) +
    "', " +
    seq.to_string() +
    ", '" +
    escape_sql(message.role.to_string()) +
    "', '" +
    escape_sql(message.content) +
    "', '" +
    escape_sql(encode_json_array(message.tool_calls)) +
    "', '" +
    escape_sql(encode_json_array(message.tool_results)) +
    "', " +
    message.tokens.to_string() +
    ", " +
    now.to_string() +
    ")"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("写入消息失败：\{message}")
    _ => raise session_error("写入消息失败")
  }
  db.exec(
    "UPDATE sessions SET updated_at = " +
    now.to_string() +
    " WHERE id = '" +
    escape_sql(session_id) +
    "'",
  ) catch {
    _ => ()
  }
  seq
}

///|
/// 追加一条消息，返回它分配的 `seq`（从 1 开始，单调不减）。
///
/// 并发安全：`SELECT MAX(seq)` + `INSERT` 放在同一事务里，
/// 且 `messages(session_id, seq)` 上有唯一索引兜底。
pub fn Session::append(
  db : @storage.Db,
  session_id : String,
  message : Message,
) -> Int32 raise SessionError {
  db.begin() catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("开启事务失败：\{message}")
    _ => raise session_error("开启事务失败")
  }
  let seq = append_in_tx(db, session_id, message) catch {
    error => {
      db.rollback() catch {
        _ => ()
      }
      raise error
    }
  }
  db.commit() catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("提交事务失败：\{message}")
    _ => raise session_error("提交事务失败")
  }
  seq
}

///|
/// 原子追加一批消息（同一事务，全部成功或全部回滚），返回各自分配的 `seq`。
///
/// E8：一次 Agent 轮次里的 assistant 回复 + 工具结果属于同一轮，
/// 中途写失败不该留下半截对话历史；调用方应把一轮要落的消息攒齐后一次提交。
/// 空数组直接返回空，不开事务。
pub fn Session::append_batch(
  db : @storage.Db,
  session_id : String,
  messages : Array[Message],
) -> Array[Int32] raise SessionError {
  if messages.length() == 0 {
    return []
  }
  db.begin() catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("开启事务失败：\{message}")
    _ => raise session_error("开启事务失败")
  }
  let seqs : Array[Int32] = []
  let failed : Ref[String] = Ref("")
  for message in messages {
    let seq : Int32? = Some(append_in_tx(db, session_id, message)) catch {
      SessionError::SessionError(message~) => {
        failed.val = message
        None
      }
    }
    match seq {
      Some(value) => seqs.push(value)
      None => break
    }
  }
  if failed.val != "" {
    db.rollback() catch {
      _ => ()
    }
    raise session_error("批量写入消息失败：\{failed.val}")
  }
  db.commit() catch {
    @storage.SqliteError::SqliteError(message~) => {
      db.rollback() catch {
        _ => ()
      }
      raise session_error("提交事务失败：\{message}")
    }
    _ => {
      db.rollback() catch {
        _ => ()
      }
      raise session_error("提交事务失败")
    }
  }
  seqs
}

///|
/// 按 `seq` 升序读回最近 `limit` 条消息（`limit=0` 表示全部）。
pub fn Session::tail(
  db : @storage.Db,
  session_id : String,
  limit~ : Int32 = 0,
) -> Array[Message] raise SessionError {
  let rows = Session::tail_with_seq(db, session_id, limit~)
  let messages : Array[Message] = []
  for (_seq, message) in rows {
    messages.push(message)
  }
  messages
}

///|
/// 同 `tail`，但带上每条消息的 `seq`。
///
/// 压缩记录按 `[from_seq, to_seq]` 区间描述「哪些消息已经被摘要」，
/// 组装上下文时要靠 `seq` 把它们挑出来。
pub fn Session::tail_with_seq(
  db : @storage.Db,
  session_id : String,
  limit~ : Int32 = 0,
) -> Array[(Int32, Message)] raise SessionError {
  let mut sql = "SELECT seq, role, content, tool_calls_json, tool_results_json, tokens" +
    " FROM messages WHERE session_id = '" +
    escape_sql(session_id) +
    "'" +
    " ORDER BY seq DESC"
  if limit > 0 {
    sql = sql + " LIMIT " + limit.to_string()
  }
  let rows = db.query_rows(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("读取消息失败：\{message}")
    _ => raise session_error("读取消息失败")
  }
  let messages : Array[(Int32, Message)] = []
  // query 返回的是倒序；先收集再反转。
  for row in rows {
    let role = Role::from_string(row.get_text(1)) catch { _ => continue }
    let tool_calls = decode_json_array(row.get_text(3))
    let tool_results = decode_json_array(row.get_text(4))
    messages.push(
      (
        row.get_int(0).to_int(),
        {
          role,
          content: row.get_text(2),
          tool_calls,
          tool_results,
          tokens: row.get_int(5).to_int(),
        },
      ),
    )
  }
  messages.rev_in_place()
  messages
}

///|
/// 按会话 id 查；不存在返回 `None`。
pub fn Session::find_by_id(
  db : @storage.Db,
  id : String,
) -> Session? raise SessionError {
  let sql = "SELECT id, agent_id, channel, peer_id, mode FROM sessions" +
    " WHERE id = '" +
    escape_sql(id) +
    "' LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("查询会话失败：\{message}")
    _ => raise session_error("查询会话失败")
  }
  match row {
    Some(value) =>
      Some({
        id: value.get_text(0),
        agent_id: value.get_text(1),
        channel: value.get_text(2),
        peer_id: value.get_text(3),
        mode: value.get_text(4),
      })
    None => None
  }
}

///|
/// 按会话 id 查，并校验归属 `(agent_id, channel, peer_id, mode)`。
///
/// 会话切换 / 历史操作必须走这里：只按 id 查会让任何拿到 id 的人读写别人的会话。
pub fn Session::find_owned(
  db : @storage.Db,
  agent_id : String,
  channel : String,
  peer_id : String,
  mode : String,
  session_id : String,
) -> Session? raise SessionError {
  let sql = "SELECT id, agent_id, channel, peer_id, mode FROM sessions" +
    " WHERE id = '" +
    escape_sql(session_id) +
    "'" +
    " AND agent_id = '" +
    escape_sql(agent_id) +
    "'" +
    " AND channel = '" +
    escape_sql(channel) +
    "'" +
    " AND peer_id = '" +
    escape_sql(peer_id) +
    "'" +
    " AND mode = '" +
    escape_sql(mode) +
    "'" +
    " LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("查询会话失败：\{message}")
    _ => raise session_error("查询会话失败")
  }
  match row {
    Some(value) =>
      Some({
        id: value.get_text(0),
        agent_id: value.get_text(1),
        channel: value.get_text(2),
        peer_id: value.get_text(3),
        mode: value.get_text(4),
      })
    None => None
  }
}

///|
/// 显式新建一个会话（**不按 peer 去重**）：控制台「新对话」用。
///
/// 与 `Session::open` 的区别：open 会把同一 (agent, channel, peer, mode)
/// 视为同一个会话（群聊/私聊连续性需要）；而用户点「新对话」是明确要一条
/// 全新的会话线，所以这里每次都插入新行，id 用时间戳 + 随机后缀保证唯一。
pub fn Session::create_new(
  db : @storage.Db,
  agent_id : String,
  channel : String,
  peer_id : String,
  mode : String,
) -> Session raise SessionError {
  let now = @env.now()
  let suffix = match @env.rand(4) {
    Some(bytes) => {
      let out = StringBuilder()
      for raw in bytes {
        out.write_string((0x100 + raw.to_int()).to_string()[1:].to_owned())
      }
      out.to_string()
    }
    None => ""
  }
  // 保证 id 唯一：同一毫秒内连点「新对话」也要拿到不同 id，
  // 所以候选 id 若已存在就追加递增序号。
  let base = "sess-" +
    now.to_string() +
    "-" +
    suffix +
    "-" +
    escape_sql(agent_id)
  let mut id = base
  let mut attempt = 0
  while attempt < 1000 {
    let clash = Session::find_by_id(db, id) catch { _ => None }
    match clash {
      Some(_) => {
        attempt = attempt + 1
        id = base + "-" + attempt.to_string()
      }
      None => break
    }
  }
  let sql = "INSERT INTO sessions (id, agent_id, channel, peer_id, mode, created_at, updated_at)" +
    " VALUES ('" +
    escape_sql(id) +
    "', '" +
    escape_sql(agent_id) +
    "', '" +
    escape_sql(channel) +
    "', '" +
    escape_sql(peer_id) +
    "', '" +
    escape_sql(mode) +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ")"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise session_error("创建会话失败：\{message}")
    _ => raise session_error("创建会话失败")
  }
  { id, agent_id, channel, peer_id, mode, }
}
