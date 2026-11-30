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
