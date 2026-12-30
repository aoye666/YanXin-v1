///|
/// 群记忆桶隔离参数：`scope=group`，`scope_id` 是群号，绝不跨群合并。
pub const GROUP_SCOPE : String = "group"
pub const GROUP_VISIBILITY : String = "group"
pub const GROUP_SOURCE : String = "group-plugin"

///|
/// 群记忆条目的 kind。
pub const CULTURE_KIND : String = "culture"
pub const MEMBER_KIND : String = "member"

///|
/// 群文化写进群记忆桶；群号为空或宿主不可用返回 false（调用方可保留待写数据）。
pub async fn write_culture(
  host : &@sidecar.Host,
  group_id : String,
  culture : GroupCulture,
) -> Bool noraise {
  guard group_id != "" else { return false }
  let _ = host.memory_write(
    GROUP_SCOPE,
    group_id,
    CULTURE_KIND,
    culture.to_json().stringify(),
    GROUP_SOURCE,
    GROUP_VISIBILITY,
  ) catch {
    _ => return false
  }
  true
}

///|
/// 成员画像写进所属群的记忆桶（按 `profile.group_id` 隔离，不跨群泄漏）。
pub async fn write_member(
  host : &@sidecar.Host,
  group_id : String,
  profile : MemberProfile,
) -> Bool noraise {
  guard group_id != "" else { return false }
  let _ = host.memory_write(
    GROUP_SCOPE,
    group_id,
    MEMBER_KIND,
    profile.to_json().stringify(),
    GROUP_SOURCE,
    GROUP_VISIBILITY,
  ) catch {
    _ => return false
  }
  true
}

///|
/// 从画像的隔离键解析出群号并写入对应群桶（跨群画像不会串桶）。
pub async fn write_profiles(
  host : &@sidecar.Host,
  profiles : Map[String, MemberProfile],
) -> Bool noraise {
  let mut ok = true
  for key, profile in profiles {
    let parts = key.split(":").collect()
    // 隔离键格式：channel:group_id:user_id；group_id 可能含 ':'，取中间段。
    let gid = if parts.length() >= 3 { parts[1].to_owned() } else { "" }
    if gid == "" || !write_member(host, gid, profile) {
      ok = false
    }
  }
  ok
}
