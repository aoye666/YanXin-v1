///|
/// 注册记忆委托工具：`memory_recall` / `memory_write`。
///
/// `tool-runtime` 不实现记忆业务，只把调用委托给 `memory` 模块；
/// 桶与场景由调用方（Agent 运行上下文）注入。
/// 两个工具都接受 `timeout_ms`（默认 30s）。
pub fn register_memory_tools(
  registry : ToolRegistry,
  db : @storage.Db,
  bucket : @memory.Bucket,
  scene : @memory.RecallScene,
) -> Unit {
  registry.upsert(
    Tool::new(
      "memory_recall",
      "召回与当前会话相关的长期记忆",
      Read,
      async fn(args) {
        let query = arg_string(args, "query")
        guard query != "" else { raise tool_error("query 不能为空") }
        let limit = arg_int(args, "limit", default=10)
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let request = @memory.RecallRequest::new(bucket, scene, query).with_limit(
            limit,
          )
          let hits = @memory.recall(db, request) catch {
            _ => return err_result("记忆召回失败")
          }
          let items : Array[Json] = []
          for hit in hits {
            items.push(
              Json::object({
                "id": Json::number(hit.item.id().to_double()),
                "kind": Json::string(hit.item.kind().to_string()),
                "content": Json::string(hit.item.content()),
                "importance": Json::number(hit.item.importance().to_double()),
                "score": Json::number(hit.score),
              }),
            )
          }
          ok_result(Json::array(items))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("记忆召回超时（\{timeout_ms}ms）")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\"},\"limit\":{\"type\":\"integer\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"query\"]}",
    ),
  )
  registry.upsert(
    Tool::new(
      "memory_write",
      "写入一条长期记忆（自动去重合并）",
      Write,
      async fn(args) {
        let kind_text = arg_string(args, "kind", default="fact")
        let kind = @memory.MemoryKind::from_string(kind_text) catch {
          _ => raise tool_error("未知记忆类型：\{kind_text}")
        }
        let content = arg_string(args, "content")
        guard content != "" else { raise tool_error("content 不能为空") }
        let importance = arg_int(args, "importance", default=50)
        let visibility = match scene {
          @memory.Direct => @memory.Private
          @memory.GroupChat => @memory.Group
        }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let item = @memory.write_with_dedupe(
            db,
            bucket,
            kind,
            content,
            "tool",
            visibility,
            importance~,
          ) catch {
            _ => return err_result("记忆写入失败")
          }
          ok_result(
            Json::object({
              "id": Json::number(item.id().to_double()),
              "kind": Json::string(item.kind().to_string()),
            }),
          )
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("记忆写入超时（\{timeout_ms}ms）")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"kind\":{\"type\":\"string\"},\"content\":{\"type\":\"string\"},\"importance\":{\"type\":\"integer\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"content\"]}",
    ),
  )
}
