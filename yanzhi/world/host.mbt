///|
/// 世界插件状态在插件存储里的 key（插件存储本身按 plugin_id 隔离）。
pub const WORLD_STATE_KEY : String = "world/state"

///|
/// 世界记忆桶的 scope 名（见 `memory` 的 `Scope::to_string`）。
pub const WORLD_SCOPE : String = "world"

///|
/// 世界事件的记忆来源标记。
pub const WORLD_SOURCE : String = "world-plugin"

///|
/// 打包存储快照：世界状态 + 还没写进 memory 的事件队列。
///
/// 快照整体落插件存储，重启后能接着上次的 tick、实体、地点与待写事件；
/// pending 不丢，宿主暂时不可用时事件不会消失。
pub fn snapshot_json(state : WorldState, pending : Array[Json]) -> Json {
  Json::object({
    "state": state.to_json(),
    "pending": Json::array(pending),
  })
}

///|
/// 从插件存储恢复快照；缺失或损坏返回 `None`（调用方退回世界模板）。
pub fn restore_snapshot(value : Json) -> (WorldState, Array[Json])? {
  let fields = match value {
    Object(map) => map
    _ => return None
  }
  let state_value = match fields.get("state") {
    Some(value) => value
    None => return None
  }
  let state = WorldState::from_json(state_value) catch {
    _ => return None
  }
  let pending : Array[Json] = []
  match fields.get("pending") {
    Some(Array(items)) =>
      for item in items {
        pending.push(item)
      }
    _ => ()
  }
  Some((state, pending))
}

///|
/// 取事件要写进记忆的正文；和 `event_to_memory` 的 content 保持一致。
fn event_content(event : Json) -> String {
  match event_to_memory(event) {
    Object(map) =>
      match map.get("content") {
        Some(String(text)) => text
        _ => event.stringify()
      }
    _ => event.stringify()
  }
}

///|
/// 把一条世界事件写进 memory 的 World 桶（`visibility = world`，私聊可召回）。
///
/// 返回 false 表示这次没写成（宿主不可用 / 没权限），调用方应把事件留在
/// pending 队列里等下一拍重试 —— 不能当成功吞掉。
pub async fn write_event(
  host : &@sidecar.Host,
  world_id : String,
  event : Json,
) -> Bool noraise {
  let content = event_content(event)
  guard content != "" else { return false }
  let _ = host.memory_write(
    WORLD_SCOPE,
    world_id,
    "event",
    content,
    WORLD_SOURCE,
    "world",
  ) catch {
    _ => return false
  }
  true
}

///|
/// 读插件存储里的世界快照；读不到返回 `None`。
pub async fn load_snapshot(host : &@sidecar.Host) -> Json? noraise {
  host.storage_get(WORLD_STATE_KEY) catch {
    _ => None
  }
}

///|
/// 把世界状态与待写队列落插件存储；失败返回 false（状态留在内存里等下一拍）。
pub async fn save_snapshot(
  host : &@sidecar.Host,
  state : WorldState,
  pending : Array[Json],
) -> Bool noraise {
  host.storage_set(WORLD_STATE_KEY, snapshot_json(state, pending)) catch {
    _ => return false
  }
  true
}
