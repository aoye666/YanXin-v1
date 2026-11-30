///|
/// 把世界事件写入 `memory` 的 World 桶（visibility = world，私聊可召回）。
pub fn write_event_to_memory(
  db : @storage.Db,
  bucket : @memory.Bucket,
  event : Json,
) -> @memory.MemoryItem raise WorldError {
  let params = event_to_memory(event)
  let content = match params {
    Object(map) =>
      match map.get("content") {
        Some(String(text)) => text
        _ => event.stringify()
      }
    _ => event.stringify()
  }
  @memory.write_memory(
    db,
    bucket,
    @memory.Event,
    content,
    "world-plugin",
    @memory.World,
  ) catch {
    _ => raise world_error("世界事件写入记忆失败")
  }
}
