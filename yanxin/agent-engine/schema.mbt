///|
/// agent-engine 的数据库迁移。
///
/// 六张表（对应 SPEC §数据模型）：
/// - `agents`：Agent 定义（人格目录、创建/更新时间）
/// - `sessions`：会话（按渠道 + 对端 + 模式）
/// - `messages`：消息（`seq` 单调，便于恢复与压缩）
/// - `tasks`：任务（状态机 + 工作区）
/// - `task_runs`：任务运行记录（尝试、起止、退出码、摘要）
/// - `compressions`：上下文压缩记录（可回滚）
///
/// 索引设计：
/// - `sessions(agent_id, channel, peer_id)`：按「谁在哪个渠道找我」查会话；
/// - `messages(session_id, seq)` 唯一：保证同一会话内 `seq` 不重号；
/// - `tasks(agent_id, state)`：看板按状态过滤；
/// - `compressions(session_id)`：按会话查压缩历史。
pub fn agent_engine_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "agent_engine_init",
    "CREATE TABLE IF NOT EXISTS agents (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  name TEXT NOT NULL,\n" +
    "  persona_dir TEXT NOT NULL,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS sessions (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  agent_id TEXT NOT NULL,\n" +
    "  channel TEXT NOT NULL,\n" +
    "  peer_id TEXT NOT NULL,\n" +
    "  mode TEXT NOT NULL,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL,\n" +
    "  FOREIGN KEY (agent_id) REFERENCES agents(id)\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_sessions_agent_peer\n" +
    "  ON sessions(agent_id, channel, peer_id);\n" +
    "CREATE TABLE IF NOT EXISTS messages (\n" +
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n" +
    "  session_id TEXT NOT NULL,\n" +
    "  seq INTEGER NOT NULL,\n" +
    "  role TEXT NOT NULL,\n" +
    "  content TEXT NOT NULL,\n" +
    "  tool_calls_json TEXT,\n" +
    "  tool_results_json TEXT,\n" +
    "  tokens INTEGER NOT NULL DEFAULT 0,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  FOREIGN KEY (session_id) REFERENCES sessions(id)\n" +
    ");\n" +
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_session_seq\n" +
    "  ON messages(session_id, seq);\n" +
    "CREATE TABLE IF NOT EXISTS tasks (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  agent_id TEXT NOT NULL,\n" +
    "  session_id TEXT,\n" +
    "  title TEXT NOT NULL,\n" +
    "  state TEXT NOT NULL,\n" +
    "  workspace TEXT NOT NULL,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL,\n" +
    "  FOREIGN KEY (agent_id) REFERENCES agents(id)\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_tasks_agent_state ON tasks(agent_id, state);\n" +
    "CREATE TABLE IF NOT EXISTS task_runs (\n" +
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n" +
    "  task_id TEXT NOT NULL,\n" +
    "  attempt INTEGER NOT NULL,\n" +
    "  started_at INTEGER NOT NULL,\n" +
    "  finished_at INTEGER,\n" +
    "  exit_code INTEGER,\n" +
    "  summary TEXT,\n" +
    "  FOREIGN KEY (task_id) REFERENCES tasks(id)\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_task_runs_task ON task_runs(task_id);\n" +
    "CREATE TABLE IF NOT EXISTS compressions (\n" +
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n" +
    "  session_id TEXT NOT NULL,\n" +
    "  from_seq INTEGER NOT NULL,\n" +
    "  to_seq INTEGER NOT NULL,\n" +
    "  summary TEXT NOT NULL,\n" +
    "  tokens_before INTEGER NOT NULL,\n" +
    "  tokens_after INTEGER NOT NULL,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  reverted_at INTEGER,\n" +
    "  FOREIGN KEY (session_id) REFERENCES sessions(id)\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_compressions_session\n" +
    "  ON compressions(session_id);",
  )
}

///|
/// 增量迁移：messages 增加 `reasoning` 列（思维链，可折叠展示）。
/// 旧库已应用 init（按 name 去重不会重跑），故用独立迁移名补列。
pub fn agent_engine_reasoning_migration() -> @storage.Migration {
  @storage.Migration::new(
    2, "agent_engine_reasoning", "ALTER TABLE messages ADD COLUMN reasoning TEXT NOT NULL DEFAULT '';",
  )
}
