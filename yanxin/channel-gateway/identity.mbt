///|
/// owner 身份绑定。
pub struct Identity {
  id : String
  channel : String
  platform_user_id : String
  owner : Bool
}

///|
pub fn Identity::new(
  channel : String,
  platform_user_id : String,
  owner~ : Bool = true,
) -> Identity {
  { id: channel + ":" + platform_user_id, channel, platform_user_id, owner, }
}

///|
/// 群成员档案。
pub struct GroupMember {
  channel : String
  group_id : String
  platform_user_id : String
  nickname : String
  first_seen : UInt64
  last_seen : UInt64
}

///|
/// 身份表：owner 多平台绑定 + 群成员档案。
pub struct IdentityRegistry {
  db : @storage.Db
}

///|
pub fn IdentityRegistry::new(db : @storage.Db) -> IdentityRegistry {
  { db, }
}

///|
pub fn IdentityRegistry::bind_owner(
  self : IdentityRegistry,
  channel : String,
  platform_user_id : String,
) -> Unit raise ChannelError {
  let identity = Identity::new(channel, platform_user_id)
  self.db.exec(
    "INSERT OR REPLACE INTO identities (id, channel, platform_user_id, owner, created_at) VALUES ('" +
    escape_sql(identity.id) +
    "', '" +
    escape_sql(channel) +
    "', '" +
    escape_sql(platform_user_id) +
    "', 1, " +
    @env.now().to_string() +
    ")",
  ) catch {
    _ =>
      raise channel_error(
        "绑定 owner 身份失败：\{channel}:\{platform_user_id}",
      )
  }
}

///|
pub fn IdentityRegistry::is_owner(
  self : IdentityRegistry,
  channel : String,
  platform_user_id : String,
) -> Bool raise ChannelError {
  let row = self.db.query_row(
    "SELECT owner FROM identities WHERE channel = '" +
    escape_sql(channel) +
    "' AND platform_user_id = '" +
    escape_sql(platform_user_id) +
    "'",
  ) catch {
    _ => raise channel_error("查询 owner 身份失败")
  }
  match row {
    Some(value) => value.get_int(0) != 0L
    None => false
  }
}

///|
pub fn IdentityRegistry::list_owners(
  self : IdentityRegistry,
) -> Array[Identity] raise ChannelError {
  let rows = self.db.query_rows(
    "SELECT id, channel, platform_user_id, owner FROM identities WHERE owner = 1 ORDER BY id ASC",
  ) catch {
    _ => raise channel_error("查询 owner 列表失败")
  }
  let owners : Array[Identity] = []
  for row in rows {
    owners.push({
      id: row.get_text(0),
      channel: row.get_text(1),
      platform_user_id: row.get_text(2),
      owner: row.get_int(3) != 0L,
    })
  }
  owners
}

///|
/// 群成员建档（按 channel + group_id + user_id 唯一，不跨群合并）。
pub fn IdentityRegistry::upsert_group_member(
  self : IdentityRegistry,
  channel : String,
  group_id : String,
  platform_user_id : String,
  nickname~ : String = "",
) -> Unit raise ChannelError {
  let now = @env.now()
  let id = channel + ":" + group_id + ":" + platform_user_id
  let existing = self.db.query_row(
    "SELECT nickname, first_seen FROM group_members WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => raise channel_error("查询群成员失败")
  }
  let (nickname_value, first_seen) = match existing {
    Some(row) =>
      (if nickname != "" { nickname } else { row.get_text(0) }, row.get_int(1))
    None => (nickname, now.to_int64())
  }
  self.db.exec(
    "INSERT OR REPLACE INTO group_members" +
    " (id, channel, group_id, platform_user_id, nickname, first_seen, last_seen)" +
    " VALUES ('" +
    escape_sql(id) +
    "', '" +
    escape_sql(channel) +
    "', '" +
    escape_sql(group_id) +
    "', '" +
    escape_sql(platform_user_id) +
    "', '" +
    escape_sql(nickname_value) +
    "', " +
    first_seen.to_string() +
    ", " +
    now.to_string() +
    ")",
  ) catch {
    _ => raise channel_error("保存群成员失败")
  }
}

///|
pub fn IdentityRegistry::get_group_member(
  self : IdentityRegistry,
  channel : String,
  group_id : String,
  platform_user_id : String,
) -> GroupMember? raise ChannelError {
  let id = channel + ":" + group_id + ":" + platform_user_id
  let row = self.db.query_row(
    "SELECT channel, group_id, platform_user_id, nickname, first_seen, last_seen" +
    " FROM group_members WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => raise channel_error("查询群成员失败")
  }
  match row {
    Some(value) =>
      Some({
        channel: value.get_text(0),
        group_id: value.get_text(1),
        platform_user_id: value.get_text(2),
        nickname: value.get_text(3),
        first_seen: value.get_int(4).to_uint64(),
        last_seen: value.get_int(5).to_uint64(),
      })
    None => None
  }
}

///|
/// 列出一个群的成员档案（不跨群）。
pub fn IdentityRegistry::list_group_members(
  self : IdentityRegistry,
  channel : String,
  group_id : String,
) -> Array[GroupMember] raise ChannelError {
  let rows = self.db.query_rows(
    "SELECT channel, group_id, platform_user_id, nickname, first_seen, last_seen" +
    " FROM group_members WHERE channel = '" +
    escape_sql(channel) +
    "' AND group_id = '" +
    escape_sql(group_id) +
    "' ORDER BY last_seen DESC",
  ) catch {
    _ => raise channel_error("查询群成员列表失败")
  }
  let members : Array[GroupMember] = []
  for row in rows {
    members.push({
      channel: row.get_text(0),
      group_id: row.get_text(1),
      platform_user_id: row.get_text(2),
      nickname: row.get_text(3),
      first_seen: row.get_int(4).to_uint64(),
      last_seen: row.get_int(5).to_uint64(),
    })
  }
  members
}
