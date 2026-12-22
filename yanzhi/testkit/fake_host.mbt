///|
/// 记录型假宿主：实现 `sidecar.Host`，把每次调用记下来，测试据此断言
/// 「插件有没有把事件写进记忆 / 有没有请求发消息」。
///
/// 可配置的失败开关用来测「宿主不可用时插件必须把事件留在 pending」：
/// `fail_memory_write` / `fail_storage` 打开后对应调用直接抛错。
pub struct RecordingHost {
  logs : Array[(String, String)]
  storage : Map[String, Json]
  sent : Array[Json]
  memories : Array[Json]
  recalls : Array[Json]
  mut recall_result : Json
  mut send_result : Json
  mut memory_id : Int32
  mut fail_memory_write : Bool
  mut fail_storage : Bool
  mut fail_send : Bool
}

///|
pub fn RecordingHost::new() -> RecordingHost {
  {
    logs: [],
    storage: Map([]),
    sent: [],
    memories: [],
    recalls: [],
    recall_result: Json::object({ "items": Json::array([]) }),
    send_result: Json::object({ "ok": Json::boolean(true) }),
    memory_id: 1,
    fail_memory_write: false,
    fail_storage: false,
    fail_send: false,
  }
}

///|
/// 当成 `&Host` 用。
pub fn RecordingHost::as_host(self : RecordingHost) -> &@sidecar.Host {
  self
}

///|
pub fn RecordingHost::logs(self : RecordingHost) -> Array[(String, String)] {
  self.logs
}

///|
pub fn RecordingHost::sent(self : RecordingHost) -> Array[Json] {
  self.sent
}

///|
pub fn RecordingHost::memories(self : RecordingHost) -> Array[Json] {
  self.memories
}

///|
pub fn RecordingHost::recalls(self : RecordingHost) -> Array[Json] {
  self.recalls
}

///|
pub fn RecordingHost::stored(self : RecordingHost, key : String) -> Json? {
  self.storage.get(key)
}

///|
/// 预置一条存储值（模拟「上次运行留下的状态」）。
pub fn RecordingHost::preset_storage(
  self : RecordingHost,
  key : String,
  value : Json,
) -> Unit {
  self.storage[key] = value
}

///|
/// 记忆写入是否失败。
pub fn RecordingHost::set_fail_memory_write(
  self : RecordingHost,
  value : Bool,
) -> Unit {
  self.fail_memory_write = value
}

///|
/// 存储读写是否失败。
pub fn RecordingHost::set_fail_storage(self : RecordingHost, value : Bool) -> Unit {
  self.fail_storage = value
}

///|
/// 主动消息是否被拒。
pub fn RecordingHost::set_fail_send(self : RecordingHost, value : Bool) -> Unit {
  self.fail_send = value
}

///|
/// `host/memory.recall` 的固定返回值。
pub fn RecordingHost::set_recall_result(
  self : RecordingHost,
  value : Json,
) -> Unit {
  self.recall_result = value
}

///|
/// `host/message.send` 的固定返回值（核心治理的结论）。
pub fn RecordingHost::set_send_result(self : RecordingHost, value : Json) -> Unit {
  self.send_result = value
}

///|
pub impl @sidecar.Host for RecordingHost with log(self, level, message) {
  self.logs.push((level, message))
}

///|
pub impl @sidecar.Host for RecordingHost with storage_get(self, key) {
  self.storage.get(key)
}

///|
pub impl @sidecar.Host for RecordingHost with storage_set(self, key, value) {
  if self.fail_storage {
    raise @sidecar.sidecar_error("假宿主：存储不可用")
  }
  self.storage[key] = value
}

///|
pub impl @sidecar.Host for RecordingHost with message_send(
  self,
  channel,
  target,
  content,
  reason,
  urgency,
) {
  if self.fail_send {
    raise @sidecar.sidecar_error("假宿主：消息被拒绝")
  }
  self.sent.push(
    Json::object({
      "channel": Json::string(channel),
      "target": Json::string(target),
      "content": Json::string(content),
      "reason": Json::string(reason),
      "urgency": Json::number(urgency.to_double()),
    }),
  )
  self.send_result
}

///|
pub impl @sidecar.Host for RecordingHost with memory_recall(
  self,
  scope,
  scope_id,
  query,
  limit,
) {
  self.recalls.push(
    Json::object({
      "scope": Json::string(scope),
      "scope_id": Json::string(scope_id),
      "query": Json::string(query),
      "limit": Json::number(limit.to_double()),
    }),
  )
  self.recall_result
}

///|
pub impl @sidecar.Host for RecordingHost with memory_write(
  self,
  scope,
  scope_id,
  kind,
  content,
  source,
  visibility,
) {
  if self.fail_memory_write {
    raise @sidecar.sidecar_error("假宿主：记忆不可用")
  }
  self.memories.push(
    Json::object({
      "scope": Json::string(scope),
      "scope_id": Json::string(scope_id),
      "kind": Json::string(kind),
      "content": Json::string(content),
      "source": Json::string(source),
      "visibility": Json::string(visibility),
    }),
  )
  let id = self.memory_id
  self.memory_id = id + 1
  Json::object({ "id": Json::number(id.to_double()) })
}
