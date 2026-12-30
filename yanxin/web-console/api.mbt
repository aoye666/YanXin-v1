///|
/// API 处理结果。
pub struct ApiResult {
  status : Int32
  body : Json
  set_cookie : String?
}

///|
pub fn ApiResult::new(
  status : Int32,
  body : Json,
  set_cookie~ : String? = None,
) -> ApiResult {
  { status, body, set_cookie, }
}

///|
/// 控制台应用（API 层）。
pub struct ConsoleApp {
  db : @storage.Db
  auth : AuthStore
  data_dir : String
  terminal : TerminalBridge
  /// 进程内唯一的调度器实例（`serve` 里跑它的 `run`，`schedule_*` 工具也用它）。
  scheduler : @scheduler.Scheduler
  /// 对话侧终端工具用的 PTY 管理器（与 WebSocket 的 `TerminalBridge` 分开）。
  tool_terminal : @tool-runtime.TerminalManager
}

///|
pub fn ConsoleApp::new(db : @storage.Db, data_dir~ : String = "") -> ConsoleApp {
  {
    db,
    auth: AuthStore::new(db),
    data_dir,
    terminal: TerminalBridge::new(),
    scheduler: @scheduler.Scheduler::new(db),
    tool_terminal: @tool-runtime.TerminalManager::new(),
  }
}

///|
fn body_bool(body : Json, key : String) -> Bool {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(True) => true
        _ => false
      }
    _ => false
  }
}

///|
fn body_string(body : Json, key : String) -> String {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
/// 请求体里是否有这个字段（区分「传了空值」与「没传」）。
fn body_has(body : Json, key : String) -> Bool {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(_) => true
        None => false
      }
    _ => false
  }
}

///|
/// 取请求体里的原始 JSON 字段。
fn body_value(body : Json, key : String) -> Json? {
  match body {
    Object(map) => map.get(key)
    _ => None
  }
}

///|
/// 纯数字字符串 → Int64（仅接受非负十进制，避免解析半截）。
fn parse_id_text(text : String) -> Int64? {
  let trimmed = text.trim()
  guard trimmed != "" else { return None }
  let mut value = 0L
  let mut seen = false
  for c in trimmed {
    guard c >= '0' && c <= '9' else { return None }
    value = value * 10L + (c.to_int() - '0'.to_int()).to_int64()
    seen = true
  }
  if seen {
    Some(value)
  } else {
    None
  }
}

///|
/// 请求体里的整数 id（JSON 数字或十进制字符串都接受）。
fn body_int64(body : Json, key : String) -> Int64? {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(Number(value, ..)) => Some(value.to_int64())
        Some(String(text)) => parse_id_text(text)
        _ => None
      }
    _ => None
  }
}

///|
fn count_table(db : @storage.Db, table : String) -> Int32 {
  let value = db.query_int("SELECT COUNT(*) FROM " + table) catch { _ => None }
  match value {
    Some(number) => number.to_int()
    None => 0
  }
}

///|
fn table_rows(db : @storage.Db, sql : String) -> Array[@storage.Row] {
  db.query_rows(sql) catch {
    _ => []
  }
}

///|
/// 总览统计。
fn handle_overview(app : ConsoleApp) -> Json {
  let accounts = count_table(app.db, "channel_accounts")
  let jobs = count_table(app.db, "scheduled_jobs")
  let memories = count_table(app.db, "memories")
  let agents = count_table(app.db, "agents")
  let tasks = count_table(app.db, "tasks")
  json_ok(
    Json::object({
      "accounts": Json::number(accounts.to_double()),
      "jobs": Json::number(jobs.to_double()),
      "memories": Json::number(memories.to_double()),
      "agents": Json::number(agents.to_double()),
      "tasks": Json::number(tasks.to_double()),
    }),
  )
}

///|
fn handle_agents_list(app : ConsoleApp) -> Json {
  let rows = table_rows(app.db, "SELECT id, name FROM agents ORDER BY id ASC")
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "name": Json::string(row.get_text(1)),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_accounts_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, protocol, endpoint, agent, enabled FROM channel_accounts ORDER BY id ASC",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "protocol": Json::string(row.get_text(1)),
        "endpoint": Json::string(row.get_text(2)),
        "agent": Json::string(row.get_text(3)),
        "enabled": Json::boolean(row.get_int(4) != 0L),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_jobs_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, name, kind, spec, enabled FROM scheduled_jobs ORDER BY id ASC",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "name": Json::string(row.get_text(1)),
        "kind": Json::string(row.get_text(2)),
        "spec": Json::string(row.get_text(3)),
        "enabled": Json::boolean(row.get_int(4) != 0L),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_memories_search(app : ConsoleApp, query : String) -> Json {
  let escaped = query.replace_all(old="'", new="''")
  let rows = table_rows(
    app.db,
    "SELECT id, kind, content, importance, source, source_ref, visibility, created_at, updated_at FROM memories WHERE deleted_at IS NULL AND content LIKE '%" +
    escaped +
    "%' ORDER BY id DESC LIMIT 100",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "kind": Json::string(row.get_text(1)),
        "content": Json::string(row.get_text(2)),
        "importance": Json::number(row.get_int(3).to_double()),
        "source": Json::string(row.get_text(4)),
        "source_ref": Json::string(row.get_text(5)),
        "visibility": Json::string(row.get_text(6)),
        "created_at": Json::number(row.get_int(7).to_double()),
        "updated_at": Json::number(row.get_int(8).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
/// 一条记忆的 JSON 视图（含来源字段，供编辑 / 溯源回读）。
fn memory_item_json(item : @memory.MemoryItem) -> Json {
  Json::object({
    "id": Json::number(item.id().to_double()),
    "bucket_id": Json::string(item.bucket_id()),
    "kind": Json::string(item.kind().to_string()),
    "content": Json::string(item.content()),
    "source": Json::string(item.source()),
    "source_ref": Json::string(item.source_ref()),
    "importance": Json::number(item.importance().to_double()),
    "visibility": Json::string(item.visibility().to_string()),
    "created_at": Json::number(item.created_at().to_double()),
    "updated_at": Json::number(item.updated_at().to_double()),
  })
}

///|
/// 记忆是否处于软删除状态（exists && deleted_at IS NOT NULL）。
fn memory_is_deleted(app : ConsoleApp, id : Int64) -> Bool {
  let count = app.db.query_int(
    "SELECT COUNT(*) FROM memories WHERE id = " +
    id.to_string() +
    " AND deleted_at IS NOT NULL",
  ) catch {
    _ => None
  }
  match count {
    Some(value) => value > 0L
    None => false
  }
}

///|
/// `POST /api/memories`：控制台新建记忆。
async fn memory_create(app : ConsoleApp, body : Json) -> ActionOutcome {
  let content = body_string(body, "content").trim().to_owned()
  guard content != "" else { return ActionErr("记忆内容不能为空") }
  let agent_id = match body_string(body, "agent_id") {
    "" => first_agent_id(app)
    value => value
  }
  guard agent_id != "" else {
    return ActionErr("缺少 agent_id（当前还没有 Agent）")
  }
  let scope_text = match body_string(body, "scope") {
    "" => "agent"
    value => value
  }
  let scope = @memory.Scope::from_string(scope_text) catch {
    _ => return ActionErr("未知记忆范围：" + scope_text)
  }
  let scope_id = body_string(body, "scope_id")
  if (scope is @memory.Group || scope is @memory.World) && scope_id == "" {
    return ActionErr("group / world 记忆必须提供 scope_id")
  }
  let kind_text = match body_string(body, "kind") {
    "" => "fact"
    value => value
  }
  let kind = @memory.MemoryKind::from_string(kind_text) catch {
    _ => return ActionErr("未知记忆类型：" + kind_text)
  }
  let visibility_text = match body_string(body, "visibility") {
    "" => "private"
    value => value
  }
  let visibility = @memory.Visibility::from_string(visibility_text) catch {
    _ => return ActionErr("未知可见性：" + visibility_text)
  }
  let importance = match body_int64(body, "importance") {
    Some(value) => value.to_int()
    None => 50
  }
  let source = match body_string(body, "source") {
    "" => "console"
    value => value
  }
  let source_ref = body_string(body, "source_ref")
  let bucket = @memory.Bucket::get_or_create(
    app.db,
    agent_id,
    scope,
    scope_id,
  ) catch {
    _ => return ActionErr("打开记忆桶失败")
  }
  let item = @memory.write_memory(
    app.db,
    bucket,
    kind,
    content,
    source,
    visibility,
    importance~,
    source_ref~,
  ) catch {
    _ => return ActionErr("写入记忆失败")
  }
  ActionOk(memory_item_json(item))
}

///|
/// `PATCH /api/memories`：编辑内容 / 类型 / 重要度 / 可见性。
///
/// memory 包没有暴露 update 接口，这里直接改表并同步 FTS 与向量索引；
/// 内容改了但 embedding 算不出来时删掉过期向量，避免召回命中旧内容。
async fn memory_update(app : ConsoleApp, body : Json) -> ActionOutcome {
  let id = match body_int64(body, "id") {
    Some(value) => value
    None => return ActionErr("缺少记忆 id")
  }
  let existing = @memory.get_memory(app.db, id) catch {
    _ => return ActionErr("读取记忆失败")
  }
  let item = match existing {
    Some(value) => value
    None => return ActionErr("记忆不存在")
  }
  guard !memory_is_deleted(app, id) else { return ActionErr("记忆已删除") }
  let content = if body_has(body, "content") {
    body_string(body, "content").trim().to_owned()
  } else {
    item.content()
  }
  guard content != "" else { return ActionErr("记忆内容不能为空") }
  let kind = if body_has(body, "kind") {
    let text = body_string(body, "kind")
    @memory.MemoryKind::from_string(text) catch {
      _ => return ActionErr("未知记忆类型：" + text)
    }
  } else {
    item.kind()
  }
  let importance = if body_has(body, "importance") {
    match body_int64(body, "importance") {
      Some(value) => value.to_int()
      None => return ActionErr("importance 必须是整数")
    }
  } else {
    item.importance()
  }
  guard importance >= 0 && importance <= 100 else {
    return ActionErr("重要度必须在 0–100")
  }
  let visibility = if body_has(body, "visibility") {
    let text = body_string(body, "visibility")
    @memory.Visibility::from_string(text) catch {
      _ => return ActionErr("未知可见性：" + text)
    }
  } else {
    item.visibility()
  }
  let now = @env.now()
  app.db.exec(
    "UPDATE memories SET content = '" +
    escape_sql(content) +
    "', kind = '" +
    kind.to_string() +
    "', importance = " +
    importance.to_string() +
    ", visibility = '" +
    visibility.to_string() +
    "', updated_at = " +
    now.to_string() +
    " WHERE id = " +
    id.to_string(),
  ) catch {
    _ => return ActionErr("编辑记忆失败")
  }
  if content != item.content() {
    app.db.exec("DELETE FROM memories_fts WHERE memory_id = " + id.to_string()) catch {
      _ => ()
    }
    app.db.exec(
      "INSERT INTO memories_fts (content, memory_id) VALUES ('" +
      escape_sql(content) +
      "', " +
      id.to_string() +
      ")",
    ) catch {
      _ => ()
    }
    @memory.index_embedding(app.db, id, content) catch {
      _ =>
        app.db.exec(
          "DELETE FROM memory_embeddings WHERE memory_id = " + id.to_string(),
        ) catch {
          _ => ()
        }
    }
  }
  let updated = @memory.get_memory(app.db, id) catch { _ => None }
  match updated {
    Some(value) => ActionOk(memory_item_json(value))
    None => ActionErr("编辑后读取失败")
  }
}

///|
/// `DELETE /api/memories`：软删除一条记忆（保留审计可查）。
fn memory_delete(app : ConsoleApp, body : Json) -> ActionOutcome {
  let id = match body_int64(body, "id") {
    Some(value) => value
    None => return ActionErr("缺少记忆 id")
  }
  guard !memory_is_deleted(app, id) else { return ActionErr("记忆不存在或已删除") }
  let found = @memory.get_memory(app.db, id) catch { _ => None }
  match found {
    Some(_) => ()
    None => return ActionErr("记忆不存在")
  }
  @memory.soft_delete_memory(app.db, id) catch {
    _ => return ActionErr("删除记忆失败")
  }
  ActionOk(
    Json::object({
      "id": Json::number(id.to_double()),
      "deleted": Json::boolean(true),
    }),
  )
}

///|
/// 记忆来源对应的导入批次（按 `source` 匹配，倒序）。
fn memory_import_batches(
  app : ConsoleApp,
  source : String,
) -> Array[Json] {
  let rows = app.db.query_rows(
    "SELECT id, source, imported_at, count, note FROM memory_imports WHERE source = '" +
    escape_sql(source) +
    "' ORDER BY imported_at DESC LIMIT 20",
  ) catch {
    _ => []
  }
  let batches : Array[Json] = []
  for row in rows {
    batches.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "source": Json::string(row.get_text(1)),
        "imported_at": Json::number(row.get_int(2).to_double()),
        "count": Json::number(row.get_int(3).to_double()),
        "note": Json::string(row.get_text(4)),
      }),
    )
  }
  batches
}

///|
/// `GET /api/memories/trace?id=`：一条记忆 + 软删除标记 + 关联导入批次。
fn memory_trace(app : ConsoleApp, query : String) -> ActionOutcome {
  let id = match parse_id_text(query) {
    Some(value) => value
    None => return ActionErr("缺少或非法的记忆 id")
  }
  let found = @memory.get_memory(app.db, id) catch {
    _ => return ActionErr("读取记忆失败")
  }
  let item = match found {
    Some(value) => value
    None => return ActionErr("记忆不存在")
  }
  ActionOk(
    Json::object({
      "memory": memory_item_json(item),
      "deleted": Json::boolean(memory_is_deleted(app, id)),
      "imports": Json::array(memory_import_batches(app, item.source())),
    }),
  )
}

///|
/// `GET /api/memories/imports`：导入批次列表（整理批次回滚用）。
fn memory_imports(app : ConsoleApp) -> ActionOutcome {
  let rows = app.db.query_rows(
    "SELECT id, source, imported_at, count, note FROM memory_imports ORDER BY id ASC",
  ) catch {
    _ => return ActionErr("读取导入批次失败")
  }
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "source": Json::string(row.get_text(1)),
        "imported_at": Json::number(row.get_int(2).to_double()),
        "count": Json::number(row.get_int(3).to_double()),
        "note": Json::string(row.get_text(4)),
      }),
    )
  }
  ActionOk(Json::array(items))
}

///|
/// `POST /api/memories/rollback`：回滚一个导入批次。
///
/// 现有 schema 里记忆行没有 batch_id，只有 `source` 与 `created_at`；
/// 批次按 `source + 时间窗口（上一同源批次之后、本批次 imported_at 之前）`
/// 界定。窗口内的记忆软删除并移除 FTS 索引；批次记录保留并写入回滚标记。
async fn memory_rollback(app : ConsoleApp, body : Json) -> ActionOutcome {
  let batch_id = match body_int64(body, "id") {
    Some(value) => value
    None => 0L
  }
  let source = body_string(body, "source")
  let row = if batch_id > 0L {
    app.db.query_row(
      "SELECT id, source, imported_at, count, note FROM memory_imports WHERE id = " +
      batch_id.to_string(),
    ) catch {
      _ => None
    }
  } else if source != "" {
    app.db.query_row(
      "SELECT id, source, imported_at, count, note FROM memory_imports WHERE source = '" +
      escape_sql(source) +
      "' ORDER BY id DESC LIMIT 1",
    ) catch {
      _ => None
    }
  } else {
    None
  }
  let batch = match row {
    Some(value) => value
    None => {
      if batch_id > 0L {
        return ActionErr("导入批次不存在")
      }
      return ActionErr("rollback 需要批次 id 或 source")
    }
  }
  let actual_id = batch.get_int(0)
  let actual_source = batch.get_text(1)
  let imported_at = batch.get_int(2)
  let note = batch.get_text(4)
  let previous = app.db.query_int(
    "SELECT COALESCE(MAX(imported_at), 0) FROM memory_imports WHERE source = '" +
    escape_sql(actual_source) +
    "' AND imported_at < " +
    imported_at.to_string(),
  ) catch {
    _ => Some(0L)
  }
  let start = match previous {
    Some(value) => value
    None => 0L
  }
  let condition = "source = '" +
    escape_sql(actual_source) +
    "' AND created_at > " +
    start.to_string() +
    " AND created_at <= " +
    imported_at.to_string() +
    " AND deleted_at IS NULL"
  let count = app.db.query_int(
    "SELECT COUNT(*) FROM memories WHERE " + condition,
  ) catch {
    _ => return ActionErr("统计批次记忆失败")
  }
  let deleted_count = match count {
    Some(value) => value.to_int()
    None => 0
  }
  let now = @env.now()
  app.db.exec(
    "DELETE FROM memories_fts WHERE memory_id IN (SELECT id FROM memories WHERE " +
    condition +
    ")",
  ) catch {
    _ => ()
  }
  app.db.exec(
    "UPDATE memories SET deleted_at = " +
    now.to_string() +
    ", updated_at = " +
    now.to_string() +
    " WHERE " +
    condition,
  ) catch {
    _ => return ActionErr("回滚记忆失败")
  }
  let rolled_note = if note == "" {
    "rolled_back@" + now.to_string()
  } else {
    note + " rolled_back@" + now.to_string()
  }
  app.db.exec(
    "UPDATE memory_imports SET note = '" +
    escape_sql(rolled_note) +
    "' WHERE id = " +
    actual_id.to_string(),
  ) catch {
    _ => ()
  }
  ActionOk(
    Json::object({
      "batch_id": Json::number(actual_id.to_double()),
      "source": Json::string(actual_source),
      "deleted_count": Json::number(deleted_count.to_double()),
      "rolled_back_at": Json::number(now.to_double()),
    }),
  )
}

///|
/// 日志：V1 的日志走文件 sink（`<data-dir>/logs/*.log`，JSON 行），没有 `logs` 表，
/// 所以这里直接 tail 最新的日志文件。
async fn handle_logs_query(app : ConsoleApp) -> Json {
  let entries = tail_logs(app.data_dir, 100)
  json_ok(Json::array(entries))
}

///|
/// 能力/插件：扫 `<data-dir>/plugins/<id>/manifest.json`（V1 现在的安装方式），
/// 而不是查 `plugins` 表——表只在走 plugin-system 注册流程时才有数据。
async fn handle_plugins_list(app : ConsoleApp) -> Json {
  let items = list_installed_plugins(app.data_dir)
  let registry = @plugin-system.list_plugins(app.db) catch { _ => [] }
  let statuses : Map[String, String] = Map([])
  for record in registry {
    statuses[record.manifest().id()] = record.status().to_string()
  }
  let merged : Array[Json] = []
  for item in items {
    match item {
      Object(fields) => {
        let id = match fields.get("id") {
          Some(String(text)) => text
          _ => ""
        }
        let status = match statuses.get(id) {
          Some(value) => value
          None => "inactive"
        }
        fields["status"] = Json::string(status)
        merged.push(Json::object(fields))
      }
      _ => merged.push(item)
    }
  }
  json_ok(Json::array(merged))
}

///|
fn handle_system_info(app : ConsoleApp) -> Json {
  json_ok(
    Json::object({
      "name": Json::string("yanxin"),
      "version": Json::string("0.1.0"),
      "data_dir": Json::string(app.data_dir),
      "now": Json::number(@env.now().to_double()),
    }),
  )
}

///|
fn handle_tasks_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, agent_id, title, state, workspace, created_at FROM tasks ORDER BY created_at DESC LIMIT 100",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "agent_id": Json::string(row.get_text(1)),
        "title": Json::string(row.get_text(2)),
        "state": Json::string(row.get_text(3)),
        "workspace": Json::string(row.get_text(4)),
        "created_at": Json::number(row.get_int(5).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_sessions_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, agent_id, channel, peer_id, mode, updated_at FROM sessions ORDER BY updated_at DESC LIMIT 100",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "agent_id": Json::string(row.get_text(1)),
        "channel": Json::string(row.get_text(2)),
        "peer_id": Json::string(row.get_text(3)),
        "mode": Json::string(row.get_text(4)),
        "updated_at": Json::number(row.get_int(5).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_session_messages(app : ConsoleApp, session_id : String) -> Json {
  let escaped = session_id.replace_all(old="'", new="''")
  let base = "SELECT id, seq, role, content, tokens, created_at FROM messages WHERE session_id = '" +
    escaped +
    "' ORDER BY seq ASC LIMIT 200"
  let with_reasoning = "SELECT id, seq, role, content, tokens, created_at, reasoning FROM messages WHERE session_id = '" +
    escaped +
    "' ORDER BY seq ASC LIMIT 200"
  // 旧库可能尚无 reasoning 列，回退到不带它的查询。
  let mut has_reasoning = true
  let rows = table_rows(app.db, with_reasoning)
  let rows = if rows.length() == 0 {
    let fallback = table_rows(app.db, base)
    if fallback.length() > 0 {
      has_reasoning = false
    }
    fallback
  } else {
    rows
  }
  let items : Array[Json] = []
  for row in rows {
    let fields : Map[String, Json] = Map([
      ("id", Json::number(row.get_int(0).to_double())),
      ("seq", Json::number(row.get_int(1).to_double())),
      ("role", Json::string(row.get_text(2))),
      ("content", Json::string(row.get_text(3))),
      ("tokens", Json::number(row.get_int(4).to_double())),
      ("created_at", Json::number(row.get_int(5).to_double())),
    ])
    if has_reasoning {
      fields["reasoning"] = Json::string(row.get_text(6))
    }
    items.push(Json::object(fields))
  }
  json_ok(Json::array(items))
}

///|
/// 单个十六进制字符 → 数值；非法返回 -1。
fn hex_val(u : UInt16) -> Int32 {
  if u >= 48 && u <= 57 {
    (u - 48).to_int()
  } else if u >= 97 && u <= 102 {
    (u - 97 + 10).to_int()
  } else if u >= 65 && u <= 70 {
    (u - 65 + 10).to_int()
  } else {
    -1
  }
}

///|
/// percent-decode（%XX → 字节，+ → 空格），支持 UTF-8 多字节（中文文件名）。
pub fn url_decode(s : String) -> String {
  let out = StringBuilder()
  let pend : Array[Byte] = []
  let flush = fn() {
    if pend.length() > 0 {
      out.write_string(@utf8.decode(Bytes::from_array(pend)) catch { _ => "" })
      pend.clear()
    }
  }
  let mut i = 0
  while i < s.length() {
    let u = s[i]
    if u == 37 && i + 2 < s.length() {
      let a = hex_val(s[i + 1])
      let b = hex_val(s[i + 2])
      if a >= 0 && b >= 0 {
        pend.push((a * 16 + b).to_byte())
        i = i + 3
        continue
      }
    }
    flush()
    if u == 43 {
      out.write_string(" ")
      i = i + 1
    } else {
      match s.get_char(i) {
        Some(c) => {
          out.write_string("\{c}")
          i = i + (if c.to_int() > 0xFFFF { 2 } else { 1 })
        }
        None => i = i + 1
      }
    }
  }
  flush()
  out.to_string()
}

///|
/// body 里的 enabled（缺省 true）。
fn enabled_of(body : Json) -> Bool {
  match body {
    Object(map) =>
      match map.get("enabled") {
        Some(False) => false
        _ => true
      }
    _ => true
  }
}

///|
/// 从 path 中取查询参数（如 `/api/x?query=a&limit=10`），值做 URL 解码。
fn query_param(path : String, name : String) -> String {
  let query = match path.find("?") {
    Some(index) => path[index + 1:].to_owned()
    None => return ""
  }
  let prefix = name + "="
  match query.find(prefix) {
    Some(index) => {
      let start = index + prefix.length()
      let rest = query[start:]
      let raw = match rest.find("&") {
        Some(end) => rest[:end].to_owned()
        None => rest.to_owned()
      }
      url_decode(raw)
    }
    None => ""
  }
}

///|
/// `GET /api/wizard`：完整向导状态（含各步产物是否存在）。
async fn handle_wizard_state(app : ConsoleApp) -> Json {
  let state = wizard_state(app.db, app.data_dir)
  json_ok(state.to_json())
}

///|
fn require_auth(app : ConsoleApp, cookie : String) -> Bool {
  match parse_cookie(cookie, "yanxin_session") {
    Some(token) => app.auth.verify_session(token) catch { _ => false }
    None => false
  }
}

///|
/// CSRF 校验：接受「session token 本身」或「由它派生的 CSRF 值」。
///
/// 早期实现只认 `csrf == session_token`，但 session cookie 是 `HttpOnly`，
/// 浏览器 JS 读不到，于是页面上所有写操作都会 403。现在服务端渲染页面时
/// 把派生值写进 `<meta name="csrf-token">`，JS 读它并放到请求头里。
pub fn require_csrf(cookie : String, csrf : String) -> Bool {
  if csrf == "" {
    return false
  }
  match parse_cookie(cookie, "yanxin_session") {
    Some(token) => csrf == token || csrf == csrf_for_session(token)
    None => false
  }
}

///|
/// 统一 API 入口：写操作在返回前落一条审计日志。
///
/// `cookie` 是原始 `Cookie` 头；`csrf` 是 `X-CSRF-Token`；
/// `ip` 用于登录限流与审计。
pub async fn handle_api(
  app : ConsoleApp,
  method : String,
  path : String,
  body : Json,
  cookie~ : String = "",
  csrf~ : String = "",
  ip~ : String = "127.0.0.1",
) -> ApiResult raise ConsoleError {
  let result = dispatch_api(app, method, path, body, cookie~, csrf~, ip~)
  if method != "GET" {
    let event = console_audit_event(method, path, body, result.status, ip)
    append_console_audit(app, event) catch {
      _ => ()
    }
  }
  result
}

///|
/// 实际路由分派。登录失败、认证失败等提前返回的写请求也会被外层
/// `handle_api` 记进审计（包括 401 / 403）。
async fn dispatch_api(
  app : ConsoleApp,
  method : String,
  path : String,
  body : Json,
  cookie~ : String = "",
  csrf~ : String = "",
  ip~ : String = "127.0.0.1",
) -> ApiResult raise ConsoleError {
  let route = match match_route(method, path) {
    Some(name) => name
    None => return ApiResult::new(404, json_error("not_found"))
  }
  // 登录不需要会话；其余全部需要
  if route == "login" {
    if !app.auth.check_login_allowed(ip) {
      return ApiResult::new(429, json_error("too_many_attempts"))
    }
    let username = body_string(body, "username")
    let password = body_string(body, "password")
    let valid = app.auth.verify(username, password) catch { _ => false }
    let sec = load_security_settings(app.db)
    if !valid {
      app.auth.record_login_failure(
        ip,
        max_failures=sec.login_max_failures,
        lock_ms=(sec.login_lock_minutes * 60_000).to_uint64(),
      )
      return ApiResult::new(401, json_error("invalid_credentials"))
    }
    app.auth.reset_login_failures(ip)
    let token = app.auth.create_session(username) catch {
      _ => return ApiResult::new(500, json_error("session_error"))
    }
    return ApiResult::new(
      200,
      json_ok(Json::object({ "username": Json::string(username) })),
      set_cookie=Some(
        build_session_cookie(
          token,
          max_age_seconds=sec.session_ttl_days * 86_400,
        ),
      ),
    )
  }
  // 向导状态查询不需要会话：首次启动时用户还没密码，但页面必须能知道
  // 「当前缺哪一步」。这里只暴露布尔状态与步骤名，不含任何凭据。
  //
  // async 调用会带隐式 `Error`（取消等），而 `handle_api` 的错误类型是
  // `ConsoleError`，所以这里就地收敛成 500，不向上抛。
  if route == "wizard_state" {
    let payload = handle_wizard_state(app) catch {
      _ => json_error("wizard_state_failed")
    }
    return ApiResult::new(200, payload)
  }
  // 首次初始化：还没有管理员时，允许**未登录**提交「设置管理员密码」这一步。
  // 否则第一次打开页面时既没密码可登、又进不去向导，直接死锁。
  let bootstrap_admin = route == "wizard_submit" &&
    body_string(body, "step") == "admin" &&
    count_table(app.db, "admin_users") == 0
  if !bootstrap_admin && !require_auth(app, cookie) {
    return ApiResult::new(401, json_error("unauthorized"))
  }
  if method != "GET" && !bootstrap_admin && !require_csrf(cookie, csrf) {
    return ApiResult::new(403, json_error("csrf_failed"))
  }
  match route {
    "logout" => {
      match parse_cookie(cookie, "yanxin_session") {
        Some(token) => app.auth.delete_session(token) catch { _ => () }
        None => ()
      }
      ApiResult::new(
        200,
        json_ok(Json::null()),
        set_cookie=Some(clear_session_cookie()),
      )
    }
    "overview" => ApiResult::new(200, handle_overview(app))
    "agents_list" => ApiResult::new(200, handle_agents_list(app))
    "accounts_list" => ApiResult::new(200, handle_accounts_list(app))
    "jobs_list" => ApiResult::new(200, handle_jobs_list(app))
    "memories_search" =>
      ApiResult::new(200, handle_memories_search(app, query_param(path, "query")))
    "memories_create" => {
      let outcome = memory_create(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "memories_update" => {
      let outcome = memory_update(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "memories_delete" => {
      let outcome = memory_delete(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "memories_trace" => {
      let outcome = memory_trace(app, query_param(path, "id")) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "memories_imports" => {
      let outcome = memory_imports(app) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "memories_rollback" => {
      let outcome = memory_rollback(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "logs_query" => {
      let payload = handle_logs_query(app) catch {
        _ => json_error("logs_failed")
      }
      ApiResult::new(200, payload)
    }
    "plugins_list" => {
      let payload = handle_plugins_list(app) catch {
        _ => json_error("plugins_failed")
      }
      ApiResult::new(200, payload)
    }
    "plugins_install" => {
      let id = body_string(body, "id")
      let source = match body_string(body, "source") {
        "" => body_string(body, "path")
        value => value
      }
      let outcome = install_plugin(app, id, source) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "plugins_update" => {
      let id = body_string(body, "id")
      guard id != "" else {
        return ApiResult::new(400, json_error("缺少插件 id"))
      }
      let enabled_opt = if body_has(body, "enabled") {
        Some(body_bool(body, "enabled"))
      } else {
        None
      }
      let config_opt = body_value(body, "config")
      let outcome = update_plugin(
        app,
        id,
        enabled=enabled_opt,
        config=config_opt,
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "models_list" => {
      let items = list_model_options(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "providers_list" => {
      let outcome = providers_action(app, "list", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "providers_save" => {
      let outcome = providers_action(app, "save", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "providers_delete" => {
      let outcome = providers_action(app, "delete", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "providers_discover" => {
      let outcome = providers_action(app, "discover", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_list" => {
      let outcome = browse_files(app, query_param(path, "path")) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "mcp_list" => {
      let items = list_mcp_servers(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "mcp_save" => {
      let outcome = save_mcp_server(
        app.data_dir,
        body_string(body, "name"),
        body_string(body, "transport"),
        body_string(body, "command"),
        body_string(body, "args"),
        body_string(body, "url"),
        body_string(body, "headers"),
        body_string(body, "risk"),
        enabled_of(body),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "mcp_delete" => {
      let outcome = delete_mcp_server(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "mcp_test" => {
      let outcome = test_mcp_server(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_list" => {
      let items = list_a2a_agents(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "a2a_save" => {
      let outcome = save_a2a_agent(
        app.data_dir,
        body_string(body, "name"),
        body_string(body, "base_url"),
        enabled_of(body),
        token=body_string(body, "token"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_delete" => {
      let outcome = delete_a2a_agent(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_test" => {
      let outcome = test_a2a_agent(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_token" => {
      let token = ensure_a2a_token(app.data_dir) catch { _ => "" }
      ApiResult::new(
        200,
        json_ok(Json::object({ "token": Json::string(token) })),
      )
    }
    "files_read" => {
      let outcome = files_action(app, "read", query_param(path, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_write" => {
      let outcome = files_action(app, "write", body_string(body, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_mkdir" => {
      let outcome = files_action(app, "mkdir", body_string(body, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_delete" => {
      let outcome = files_action(app, "delete", body_string(body, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_create" => {
      let outcome = create_task(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_cancel" => {
      let outcome = cancel_task(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_list" => ApiResult::new(200, handle_tasks_list(app))
    "sessions_list" => ApiResult::new(200, handle_sessions_list(app))
    "session_messages" =>
      ApiResult::new(200, handle_session_messages(app, query_param(path, "id")))
    "system_info" => ApiResult::new(200, handle_system_info(app))
    "wizard_submit" => {
      let step = body_string(body, "step")
      let result = wizard_submit(app.db, app.auth, app.data_dir, step, body) catch {
        _ => WizardErr("wizard_failed")
      }
      // 首次设完管理员密码后直接发一个会话，省掉"刚设完还要再登一次"。
      if bootstrap_admin && step == "admin" && result.status() == 200 {
        let username = body_string(body, "username")
        let user = if username == "" { "admin" } else { username }
        let token = app.auth.create_session(user) catch { _ => "" }
        if token != "" {
          return ApiResult::new(
            200,
            result.to_json(),
            set_cookie=Some(
              build_session_cookie(
                token,
                max_age_seconds=load_security_settings(app.db).session_ttl_days *
                  86_400,
              ),
            ),
          )
        }
      }
      ApiResult::new(result.status(), result.to_json())
    }
    "agents_create" => {
      let outcome = create_agent(
        app,
        body_string(body, "id"),
        body_string(body, "name"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "persona_read" => {
      let outcome = read_persona(
        app,
        query_param(path, "agent_id"),
        query_param(path, "file"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "persona_write" => {
      let outcome = write_persona(
        app,
        body_string(body, "agent_id"),
        body_string(body, "file"),
        body_string(body, "content"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "agents_update" => {
      let outcome = rename_agent(
        app,
        body_string(body, "id"),
        body_string(body, "name"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "agents_delete" => {
      let outcome = delete_agent(app, body_string(body, "id")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "accounts_save" => {
      let id = body_string(body, "id")
      let protocol = body_string(body, "protocol")
      let agent = body_string(body, "agent")
      guard id != "" && protocol != "" && agent != "" else {
        return ApiResult::new(400, json_error("missing_fields"))
      }
      let escaped_id = id.replace_all(old="'", new="''")
      app.db.exec(
        "INSERT OR REPLACE INTO channel_accounts (id, protocol, endpoint, key_ref, agent, enabled, created_at, updated_at) VALUES ('" +
        escaped_id +
        "', '" +
        protocol.replace_all(old="'", new="''") +
        "', '" +
        body_string(body, "endpoint").replace_all(old="'", new="''") +
        "', '" +
        body_string(body, "key_ref").replace_all(old="'", new="''") +
        "', '" +
        agent.replace_all(old="'", new="''") +
        "', 1, " +
        @env.now().to_string() +
        ", " +
        @env.now().to_string() +
        ")",
      ) catch {
        _ => return ApiResult::new(500, json_error("save_account_failed"))
      }
      // C7：保存账号时同步按协议声明的能力矩阵落库。
      let registry = @channel-gateway.AccountRegistry::new(app.db)
      registry.save_capability(id, @channel-gateway.CapabilityMatrix::for_channel(protocol)) catch {
        _ => ()
      }
      ApiResult::new(200, json_ok(Json::object({ "id": Json::string(id) })))
    }
    "chat_send" => {
      let agent_id = body_string(body, "agent_id")
      let peer_id = body_string(body, "peer_id")
      let content = body_string(body, "content")
      let mode_name = body_string(body, "mode")
      let mode_value = if mode_name == "" { "companion" } else { mode_name }
      let failures : Array[String] = []
      let outcome : ChatOutcome? = try {
        let value = send_message(
          app.db,
          app.data_dir,
          agent_id,
          peer_id,
          content,
          mode_name=mode_value,
        ) catch {
          e => raise e
        }
        Some(value)
      } catch {
        ChatError(message~) => {
          failures.push(message)
          None
        }
        _ => {
          failures.push("chat_failed")
          None
        }
      }
      match outcome {
        Some(value) => ApiResult::new(200, json_ok(value.to_json()))
        None => {
          let reason = if failures.length() > 0 {
            failures[0]
          } else {
            "chat_failed"
          }
          if reason == "no_provider" {
            ApiResult::new(503, json_error("no_provider"))
          } else {
            ApiResult::new(400, json_error(reason))
          }
        }
      }
    }
    "jobs_save" => {
      let id = body_string(body, "id")
      let name = body_string(body, "name")
      let kind_text = body_string(body, "kind")
      let spec = body_string(body, "spec")
      guard name != "" && kind_text != "" && spec != "" else {
        return ApiResult::new(400, json_error("missing_fields"))
      }
      let kind = @scheduler.JobKind::from_string(kind_text) catch {
        _ => return ApiResult::new(400, json_error("invalid_kind"))
      }
      let scheduler = app.scheduler
      let job_id = if id != "" { id } else { "job-" + @env.now().to_string() }
      let payload = body_string(body, "payload")
      let draft = @scheduler.Job::new(job_id, name, kind, spec, payload~)
      let next = draft.next_fire(
        @env.now().to_double(),
        scheduler.tz_offset_minutes(),
      ) catch {
        _ => return ApiResult::new(400, json_error("invalid_spec"))
      }
      let job = @scheduler.Job::new(
        job_id,
        name,
        kind,
        spec,
        payload~,
        next_fire_at=next,
      )
      scheduler.save(job) catch {
        _ => return ApiResult::new(500, json_error("save_job_failed"))
      }
      let next_value = match next {
        Some(value) => Json::number(value)
        None => Json::null()
      }
      ApiResult::new(
        200,
        json_ok(
          Json::object({
            "id": Json::string(job_id),
            "next_fire_at": next_value,
          }),
        ),
      )
    }
    "settings_get" => ApiResult::new(200, json_ok(load_system_settings(app.db).to_json()))
    "settings_save" => {
      let outcome = save_system_settings(app.db, body)
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "security_get" =>
      ApiResult::new(200, json_ok(load_security_settings(app.db).to_json()))
    "security_save" => {
      let outcome = save_security_settings(app.db, body)
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "backups_list" => {
      let items = list_backups(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "backups_create" => {
      let outcome = create_backup(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "backups_restore" => {
      let outcome = restore_backup(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "plugin_pages_list" => {
      let pages = plugin_page_descriptors(app.data_dir) catch {
        _ => []
      }
      ApiResult::new(200, json_ok(Json::array(pages)))
    }
    "attachments_upload" => {
      let outcome = upload_attachment(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "attachments_read" => {
      let outcome = read_attachment(app, query_param(path, "path")) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "memories_options" => ApiResult::new(
      200,
      json_ok(
        Json::object({
          "visibilities": Json::array([
            Json::string("private"),
            Json::string("group"),
            Json::string("world"),
            Json::string("console"),
          ]),
          "kinds": Json::array([
            Json::string("fact"),
            Json::string("preference"),
            Json::string("event"),
            Json::string("relationship"),
            Json::string("profile"),
          ]),
          "scopes": Json::array([
            Json::string("agent"),
            Json::string("group"),
            Json::string("world"),
          ]),
        }),
      ),
    )
    "tasks_resume" => {
      let outcome = resume_task(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_artifacts" => {
      let outcome = task_artifacts(app, query_param(path, "id")) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    _ => ApiResult::new(404, json_error("not_found"))
  }
}
