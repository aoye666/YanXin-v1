///|
/// SQL 字符串转义。
fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 一个渠道账号。
pub struct ChannelAccount {
  id : String
  protocol : String
  endpoint : String
  key_ref : String
  agent : String
  enabled : Bool
  /// C7：按账号落库的能力矩阵 JSON；空串表示回退到协议默认矩阵。
  capability_json : String
}

///|
pub fn ChannelAccount::new(
  id : String,
  protocol : String,
  agent : String,
  endpoint~ : String = "",
  key_ref~ : String = "",
  enabled~ : Bool = true,
  capability_json~ : String = "",
) -> ChannelAccount {
  { id, protocol, endpoint, key_ref, agent, enabled, capability_json, }
}

///|
/// 能力矩阵：优先取账号落库值，空串时按协议现算（C7）。
pub fn ChannelAccount::capability(self : ChannelAccount) -> CapabilityMatrix {
  if self.capability_json != "" {
    let parsed = @json.parse(self.capability_json) catch {
      _ => return CapabilityMatrix::for_channel(self.protocol)
    }
    return CapabilityMatrix::from_json(parsed)
  }
  CapabilityMatrix::for_channel(self.protocol)
}

///|
/// 账号注册表。
pub struct AccountRegistry {
  db : @storage.Db
}

///|
pub fn AccountRegistry::new(db : @storage.Db) -> AccountRegistry {
  { db, }
}

///|
/// 兼容存量库：若 `channel_accounts` 还没有 `capability` 列，就地补上（C7）。
/// 这样即使外部 cmd 只注册了 `channel_migration()`，能力落库也能生效。
fn AccountRegistry::ensure_capability_column(self : AccountRegistry) -> Unit raise ChannelError {
  let rows = self.db.query_rows("PRAGMA table_info(channel_accounts)") catch {
    _ => return
  }
  for row in rows {
    if row.get_text(1) == "capability" {
      return
    }
  }
  self.db.exec(
    "ALTER TABLE channel_accounts ADD COLUMN capability TEXT NOT NULL DEFAULT ''",
  ) catch {
    _ => raise channel_error("补齐 capability 列失败")
  }
}

///|
fn row_to_account(row : @storage.Row) -> ChannelAccount {
  {
    id: row.get_text(0),
    protocol: row.get_text(1),
    endpoint: row.get_text(2),
    key_ref: row.get_text(3),
    agent: row.get_text(4),
    enabled: row.get_int(5) != 0L,
    capability_json: row.get_text(6),
  }
}

///|
pub fn AccountRegistry::save(
  self : AccountRegistry,
  account : ChannelAccount,
) -> Unit raise ChannelError {
  self.ensure_capability_column()
  let now = @env.now()
  let sql = "INSERT OR REPLACE INTO channel_accounts" +
    " (id, protocol, endpoint, key_ref, agent, enabled, capability, created_at, updated_at)" +
    " VALUES ('" +
    escape_sql(account.id) +
    "', '" +
    escape_sql(account.protocol) +
    "', '" +
    escape_sql(account.endpoint) +
    "', '" +
    escape_sql(account.key_ref) +
    "', '" +
    escape_sql(account.agent) +
    "', " +
    (if account.enabled { "1" } else { "0" }) +
    ", " +
    "'" +
    escape_sql(account.capability_json) +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ")"
  self.db.exec(sql) catch {
    _ => raise channel_error("保存渠道账号失败：\{account.id}")
  }
}

///|
pub fn AccountRegistry::get(
  self : AccountRegistry,
  id : String,
) -> ChannelAccount? raise ChannelError {
  self.ensure_capability_column()
  let row = self.db.query_row(
    "SELECT id, protocol, endpoint, key_ref, agent, enabled, capability FROM channel_accounts WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => raise channel_error("查询渠道账号失败：\{id}")
  }
  match row {
    Some(value) => Some(row_to_account(value))
    None => None
  }
}

///|
pub fn AccountRegistry::list(
  self : AccountRegistry,
) -> Array[ChannelAccount] raise ChannelError {
  self.ensure_capability_column()
  let rows = self.db.query_rows(
    "SELECT id, protocol, endpoint, key_ref, agent, enabled, capability FROM channel_accounts ORDER BY id ASC",
  ) catch {
    _ => raise channel_error("查询渠道账号列表失败")
  }
  let accounts : Array[ChannelAccount] = []
  for row in rows {
    accounts.push(row_to_account(row))
  }
  accounts
}

///|
pub fn AccountRegistry::delete(
  self : AccountRegistry,
  id : String,
) -> Unit raise ChannelError {
  self.ensure_capability_column()
  self.db.exec(
    "DELETE FROM channel_accounts WHERE id = '" + escape_sql(id) + "'",
  ) catch {
    _ => raise channel_error("删除渠道账号失败：\{id}")
  }
}

///|
pub fn AccountRegistry::set_enabled(
  self : AccountRegistry,
  id : String,
  enabled : Bool,
) -> Unit raise ChannelError {
  self.ensure_capability_column()
  self.db.exec(
    "UPDATE channel_accounts SET enabled = " +
    (if enabled { "1" } else { "0" }) +
    ", updated_at = " +
    @env.now().to_string() +
    " WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => raise channel_error("更新渠道账号状态失败：\{id}")
  }
}

///|
/// 按账号持久化能力矩阵（C7）。
pub fn AccountRegistry::save_capability(
  self : AccountRegistry,
  id : String,
  capability : CapabilityMatrix,
) -> Unit raise ChannelError {
  self.ensure_capability_column()
  self.db.exec(
    "UPDATE channel_accounts SET capability = '" +
    escape_sql(capability.to_json().stringify()) +
    "', updated_at = " +
    @env.now().to_string() +
    " WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => raise channel_error("保存渠道能力矩阵失败：\{id}")
  }
}

///|
/// 查询账号能力矩阵：落库值优先，空串回退到协议默认矩阵（C7）。
pub fn AccountRegistry::capability_of(
  self : AccountRegistry,
  id : String,
) -> CapabilityMatrix? raise ChannelError {
  match self.get(id) {
    Some(account) => Some(account.capability())
    None => None
  }
}
