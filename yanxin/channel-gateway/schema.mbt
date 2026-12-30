///|
/// channel-gateway 模块的数据库迁移。
///
/// 三张表：
/// - `channel_accounts`：账号注册表（协议 / endpoint / 凭据引用 / 绑定 Agent / 启用）
/// - `identities`：owner 身份表（渠道 + 平台用户 ID → owner）
/// - `group_members`：群成员档案（渠道 + 群 + 平台用户 ID，群内独立）
pub fn channel_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "channel_init",
    "CREATE TABLE IF NOT EXISTS channel_accounts (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  protocol TEXT NOT NULL,\n" +
    "  endpoint TEXT NOT NULL DEFAULT '',\n" +
    "  key_ref TEXT NOT NULL DEFAULT '',\n" +
    "  agent TEXT NOT NULL,\n" +
    "  enabled INTEGER NOT NULL DEFAULT 1,\n" +
    "  capability TEXT NOT NULL DEFAULT '',\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS identities (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  channel TEXT NOT NULL,\n" +
    "  platform_user_id TEXT NOT NULL,\n" +
    "  owner INTEGER NOT NULL DEFAULT 0,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  UNIQUE (channel, platform_user_id)\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS group_members (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  channel TEXT NOT NULL,\n" +
    "  group_id TEXT NOT NULL,\n" +
    "  platform_user_id TEXT NOT NULL,\n" +
    "  nickname TEXT NOT NULL DEFAULT '',\n" +
    "  first_seen INTEGER NOT NULL,\n" +
    "  last_seen INTEGER NOT NULL,\n" +
    "  UNIQUE (channel, group_id, platform_user_id)\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_group_members_group\n" +
    "  ON group_members(channel, group_id);",
  )
}

///|
/// 增量迁移：C7 能力矩阵按账号落库。
/// 空字符串表示「尚未写入」，读取时回退到协议默认矩阵，兼容存量账号。
pub fn channel_capability_migration() -> @storage.Migration {
  @storage.Migration::new(
    2,
    "channel_capability",
    "ALTER TABLE channel_accounts ADD COLUMN capability TEXT NOT NULL DEFAULT '';",
  )
}

///|
/// channel-gateway 的全部迁移（供 cmd/yanxin 与控制台统一注册）。
pub fn channel_migrations() -> Array[@storage.Migration] {
  [channel_migration(), channel_capability_migration()]
}
