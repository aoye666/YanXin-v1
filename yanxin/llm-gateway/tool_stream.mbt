///|
/// 合并 OpenAI 流式工具调用分片。
///
/// 上游把一次工具调用拆成多个 `delta.tool_calls` 片段：
/// 第一片带 `id` / `function.name`，后续片只带 `function.arguments` 的一部分，
/// 靠 `index` 归到同一路调用。这里按 index 累积成完整的工具调用列表，
/// 形状与 `parse_chat_response` 返回的 `tool_calls` 一致，便于直接执行。
///
/// `fragments` 是各分片的 `tool_calls` 数组（已经 `stringify` 过的原文）。
pub fn merge_tool_call_deltas(fragments : Array[Json]) -> Array[Json] {
  // index → 累积状态
  let ids : Map[Int32, String] = Map([])
  let names : Map[Int32, String] = Map([])
  let args : Map[Int32, String] = Map([])
  for fragment in fragments {
    let items = match fragment {
      Array(list) => list
      _ => []
    }
    for item in items {
      let fields = match item {
        Object(map) => map
        _ => continue
      }
      let index = match fields.get("index") {
        Some(Number(value, ..)) => value.to_int()
        _ => 0
      }
      match fields.get("id") {
        Some(String(value)) if value != "" => ids[index] = value
        _ => ()
      }
      let func = match fields.get("function") {
        Some(Object(inner)) => inner
        _ => Map([])
      }
      match func.get("name") {
        Some(String(value)) if value != "" =>
          names[index] = (names.get(index) |> Option::unwrap_or_default) + value
        _ => ()
      }
      match func.get("arguments") {
        Some(String(value)) =>
          args[index] = (args.get(index) |> Option::unwrap_or_default) + value
        _ => ()
      }
    }
  }
  let out : Array[Json] = []
  // 按 index 升序输出，保证多工具调用顺序稳定
  let keys : Array[Int32] = []
  for key, _ in names {
    keys.push(key)
  }
  keys.sort()
  for index in keys {
    let id = ids.get(index).unwrap_or("")
    let name = names.get(index).unwrap_or("")
    let arguments = args.get(index).unwrap_or("{}")
    out.push(
      Json::object({
        "id": Json::string(
          if id == "" {
            "call_" + index.to_string()
          } else {
            id
          },
        ),
        "type": Json::string("function"),
        "function": Json::object({
          "name": Json::string(name),
          "arguments": Json::string(
            if arguments == "" {
              "{}"
            } else {
              arguments
            },
          ),
        }),
      }),
    )
  }
  out
}
