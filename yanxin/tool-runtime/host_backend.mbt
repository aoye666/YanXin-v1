// 插件宿主能力的记忆后端：把 `host/memory.recall` / `host/memory.write`
// 接到 `memory` 模块。见文件末尾的 `memory_host_backend`。

///|
/// 取 host 参数里的字符串字段；缺失或类型不对返回默认值。
fn host_param_string(
  params : Json,
  key : String,
  default~ : String = "",
) -> String {
  match params {
    Object(map) =>
      match map.get(key) {
        Some(String(value)) => value
        _ => default
      }
    _ => default
  }
}

///|
/// 取 host 参数里的整数字段；缺失或类型不对返回默认值。
fn host_param_int(params : Json, key : String, default~ : Int32 = 0) -> Int32 {
  match params {
    Object(map) =>
      match map.get(key) {
        Some(Number(value, ..)) => value.to_int()
        _ => default
      }
    _ => default
  }
}

///|
/// 解析 `scope` 字符串；非法值返回 `None`。
fn host_memory_scope(params : Json) -> @memory.Scope? {
  let text = host_param_string(params, "scope", default="agent")
  try {
    Some(@memory.Scope::from_string(text))
  } catch {
    _ => None
  }
}

///|
fn host_memory_recall(
  db : @storage.Db,
  agent_id : String,
  params : Json,
) -> @plugin-system.HostReply {
  let scope = match host_memory_scope(params) {
    Some(value) => value
    None =>
      return @plugin-system.HostReply::Error(
        "host/memory.recall：scope 必须是 agent / group / world",
      )
  }
  let scope_id = host_param_string(params, "scope_id")
  let query = host_param_string(params, "query")
  if query == "" {
    return @plugin-system.HostReply::Error("host/memory.recall：query 不能为空")
  }
  let raw_limit = host_param_int(params, "limit", default=10)
  let limit : Int32 = if raw_limit <= 0 {
    10
  } else if raw_limit > 50 {
    50
  } else {
    raw_limit
  }
  // 只读召回：桶不存在就当没有记忆，不为了查询创建桶。
  let bucket = @memory.Bucket::find(db, agent_id, scope, scope_id) catch {
    _ =>
      return @plugin-system.HostReply::Error("host/memory.recall：查询记忆桶失败")
  }
  let bucket = match bucket {
    Some(value) => value
    None =>
      return @plugin-system.HostReply::Result(
        Json::object({ "items": Json::array([]) }),
      )
  }
  let scene = match scope {
    @memory.Group => @memory.GroupChat
    _ => @memory.Direct
  }
  let request = @memory.RecallRequest::new(bucket, scene, query).with_limit(limit)
  let hits = @memory.recall(db, request) catch {
    _ => return @plugin-system.HostReply::Error("host/memory.recall：召回失败")
  }
  let items : Array[Json] = []
  for hit in hits {
    let item = hit.item
    items.push(
      Json::object({
        "id": Json::number(item.id().to_double()),
        "kind": Json::string(item.kind().to_string()),
        "content": Json::string(item.content()),
        "source": Json::string(item.source()),
        "visibility": Json::string(item.visibility().to_string()),
        "created_at": Json::number(item.created_at().to_double()),
      }),
    )
  }
  @plugin-system.HostReply::Result(Json::object({ "items": Json::array(items) }))
}

///|
fn host_memory_write(
  db : @storage.Db,
  agent_id : String,
  params : Json,
) -> @plugin-system.HostReply {
  let scope = match host_memory_scope(params) {
    Some(value) => value
    None =>
      return @plugin-system.HostReply::Error(
        "host/memory.write：scope 必须是 agent / group / world",
      )
  }
  let scope_id = host_param_string(params, "scope_id")
  let kind_text = host_param_string(params, "kind", default="fact")
  let kind = @memory.MemoryKind::from_string(kind_text) catch {
    _ => return @plugin-system.HostReply::Error("host/memory.write：未知 kind \{kind_text}")
  }
  let content = host_param_string(params, "content")
  if content == "" {
    return @plugin-system.HostReply::Error("host/memory.write：content 不能为空")
  }
  let source = host_param_string(params, "source", default="plugin")
  let visibility_text = host_param_string(params, "visibility")
  let visibility = if visibility_text == "" {
    match scope {
      @memory.Agent => @memory.Private
      @memory.Group => @memory.Group
      @memory.World => @memory.World
    }
  } else {
    @memory.Visibility::from_string(visibility_text) catch {
      _ =>
        return @plugin-system.HostReply::Error(
          "host/memory.write：未知 visibility \{visibility_text}",
        )
    }
  }
  let importance = host_param_int(params, "importance", default=50)
  let bucket = @memory.Bucket::get_or_create(db, agent_id, scope, scope_id) catch {
    _ => return @plugin-system.HostReply::Error("host/memory.write：打开记忆桶失败")
  }
  let item = @memory.write_with_dedupe(
    db,
    bucket,
    kind,
    content,
    source,
    visibility,
    importance~,
  ) catch {
    _ => return @plugin-system.HostReply::Error("host/memory.write：写入失败")
  }
  @plugin-system.HostReply::Result(
    Json::object({ "id": Json::number(item.id().to_double()) }),
  )
}

///|
/// 插件宿主能力的记忆后端：把 `host/memory.recall` / `host/memory.write`
/// 接到 `memory` 模块。
///
/// 与 `plugin-system` 的 `HostServices::new(memory~=...)` 配对使用：
/// ```text
/// @plugin-system.HostServices::new(
///   db, logger, agent_id, send_message,
///   memory=Some(@tool-runtime.memory_host_backend(db, agent_id)),
/// )
/// ```
///
/// 参数形状（与 `plugin-system/host.mbt` 的契约一致）：
/// - recall：`{scope, scope_id, query, limit}`；
/// - write：`{scope, scope_id, kind, content, source, visibility}`。
///
/// `agent_id` 是插件归属的 Agent（与 `HostServices.agent_id` 一致）；
/// 插件的 `scope` + `scope_id` 映射到该 Agent 下的记忆桶。
pub fn memory_host_backend(
  db : @storage.Db,
  agent_id : String,
) -> @plugin-system.HostMemoryBackend {
  async fn(op, params) {
    match op {
      "recall" => host_memory_recall(db, agent_id, params)
      "write" => host_memory_write(db, agent_id, params)
      other =>
        @plugin-system.HostReply::Error("host/memory：未知操作 \{other}")
    }
  }
}
