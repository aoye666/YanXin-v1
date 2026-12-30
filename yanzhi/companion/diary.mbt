///|
/// 日记写入 Agent 级记忆桶（`scope=agent`，`scope_id=""`），
/// 与群 / 世界记忆桶隔离，私聊可召回。
pub const DIARY_SCOPE : String = "agent"
pub const DIARY_KIND : String = "diary"
pub const DIARY_SOURCE : String = "companion-plugin"
pub const DIARY_VISIBILITY : String = "private"

///|
/// 生成一篇日记（第一版模板化，后续可接 LLM）。
pub fn build_diary(date : String, events : Array[String]) -> String {
  let builder = StringBuilder()
  builder.write_string("日期：" + date + "\n")
  if events.length() == 0 {
    builder.write_string("今天很安静，什么都没发生。")
  } else {
    builder.write_string("今天发生了这些事：\n")
    for event in events {
      builder.write_string("- " + event + "\n")
    }
  }
  builder.to_string()
}

///|
/// 把当日日记写进 Agent 级记忆；宿主不可用或日期为空返回 false。
pub async fn write_diary(
  host : &@sidecar.Host,
  date : String,
  events : Array[String],
) -> Bool noraise {
  guard date != "" else { return false }
  let content = build_diary(date, events)
  let _ = host.memory_write(
    DIARY_SCOPE,
    "",
    DIARY_KIND,
    content,
    DIARY_SOURCE,
    DIARY_VISIBILITY,
  ) catch {
    _ => return false
  }
  true
}

///|
/// 把已经生成的日记正文写进 Agent 级记忆。
pub async fn write_diary_entry(
  host : &@sidecar.Host,
  date : String,
  entry : String,
) -> Bool noraise {
  guard date != "" && entry != "" else { return false }
  let _ = host.memory_write(
    DIARY_SCOPE,
    "",
    DIARY_KIND,
    "日期：" + date + "\n" + entry,
    DIARY_SOURCE,
    DIARY_VISIBILITY,
  ) catch {
    _ => return false
  }
  true
}
