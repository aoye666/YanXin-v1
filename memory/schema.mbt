///|
/// memory 模块的数据库迁移。
///
/// 五张表 + 一张 FTS5 虚拟表：
/// - `memory_buckets`：记忆桶（agent / group / world 三 scope）
/// - `memories`：记忆条目（软删除 + 来源追溯）
/// - `memories_fts`：FTS5 全文索引（**trigram 分词器**，支持中文子串匹配）
/// - `memory_embeddings`：向量（BLOB，余弦暴力检索）
/// - `memory_imports`：迁移导入记录（幂等 + 审计）
///
/// 分词器选择说明：
///   `默认分词器`（默认）把连续中文当一个 token，`MATCH '研心'` 匹配不到
///   「研心是一个 Agent 基底」。`trigram` 支持任意子串匹配，代价是索引更大、
///   查询词需 ≥ 3 字符。个人服务规模下这个取舍合适。
pub fn memory_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "memory_init",
    "CREATE TABLE IF NOT EXISTS memory_buckets (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  agent_id TEXT NOT NULL,\n" +
    "  scope TEXT NOT NULL,\n" +
    "  scope_id TEXT NOT NULL DEFAULT '',\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  UNIQUE (agent_id, scope, scope_id)\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS memories (\n" +
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n" +
    "  bucket_id TEXT NOT NULL,\n" +
    "  kind TEXT NOT NULL,\n" +
    "  content TEXT NOT NULL,\n" +
    "  source TEXT NOT NULL,\n" +
    "  source_ref TEXT NOT NULL DEFAULT '',\n" +
    "  importance INTEGER NOT NULL DEFAULT 50,\n" +
    "  visibility TEXT NOT NULL,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL,\n" +
    "  deleted_at INTEGER,\n" +
    "  FOREIGN KEY (bucket_id) REFERENCES memory_buckets(id)\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_memories_bucket\n" +
    "  ON memories(bucket_id, deleted_at);\n" +
    "CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(\n" +
    "  content,\n" +
    "  memory_id UNINDEXED,\n" +
    "  tokenize='trigram'\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS memory_embeddings (\n" +
    "  memory_id INTEGER PRIMARY KEY,\n" +
    "  model TEXT NOT NULL,\n" +
    "  dim INTEGER NOT NULL,\n" +
    "  vector BLOB NOT NULL,\n" +
    "  FOREIGN KEY (memory_id) REFERENCES memories(id)\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS memory_imports (\n" +
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n" +
    "  source TEXT NOT NULL,\n" +
    "  imported_at INTEGER NOT NULL,\n" +
    "  count INTEGER NOT NULL,\n" +
    "  note TEXT NOT NULL DEFAULT ''\n" +
    ");",
  )
}
