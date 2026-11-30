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
}

///|
pub fn ChannelAccount::new(
  id : String,
  protocol : String,
  agent : String,
  endpoint~ : String = "",
  key_ref~ : String = "",
  enabled~ : Bool = true,
) -> ChannelAccount {
  { id, protocol, endpoint, key_ref, agent, enabled, }
}

///|
pub fn ChannelAccount::capability(self : ChannelAccount) -> CapabilityMatrix {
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
fn row_to_account(row : @storage.Row) -> ChannelAccount {
  {
    id: row.get_text(0),
    protocol: row.get_text(1),
    endpoint: row.get_text(2),
    key_ref: row.get_text(3),
    agent: row.get_text(4),
    enabled: row.get_int(5) != 0L,
  }
}

///|
pub fn AccountRegistry::save(
  self : AccountRegistry,
  account : ChannelAccount,
) -> Unit raise ChannelError {
  let now = @env.now()
  let sql = "INSERT OR REPLACE INTO channel_accounts" +
    " (id, protocol, endpoint, key_ref, agent, enabled, created_at, updated_at)" +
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
  let row = self.db.query_row(
    "SELECT id, protocol, endpoint, key_ref, agent, enabled FROM channel_accounts WHERE id = '" +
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
  let rows = self.db.query_rows(
    "SELECT id, protocol, endpoint, key_ref, agent, enabled FROM channel_accounts ORDER BY id ASC",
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
