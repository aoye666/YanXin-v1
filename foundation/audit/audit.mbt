///|
/// 追加式审计日志，带哈希链。
///
/// 每行是一个 JSON 对象，包含 `seq`、`prev_hash`、`hash` 与 `event` 字段；
/// `hash = sha256(prev_hash + seq + event_json)`。任何一行被改动都会让后续
/// 哈希校验失败。没有删除 API。
pub struct AuditLog {
  path : String
}

///|
pub fn AuditLog::new(path : String) -> AuditLog {
  { path, }
}

///|
pub fn AuditLog::path(self : AuditLog) -> String {
  self.path
}

///|
/// 审计链的上一行哈希；空文件时返回空串。
async fn last_hash(path : String) -> String {
  if !@fs.exists(path) {
    return ""
  }
  let text = @fs.read_file(path).text()
  let lines = text.split("\n")
  let mut result = ""
  for line in lines {
    let trimmed = line.trim()
    if trimmed == "" {
      continue
    }
    let parsed = @json.parse(trimmed) catch { _ => continue }
    match parsed {
      Object(map) =>
        match map.get("hash") {
          Some(String(value)) => result = value
          _ => ()
        }
      _ => ()
    }
  }
  result
}

///|
/// 审计链的下一序号；空文件时返回 1。
async fn next_seq(path : String) -> Int32 {
  if !@fs.exists(path) {
    return 1
  }
  let text = @fs.read_file(path).text()
  let mut seq = 0
  for line in text.split("\n") {
    let trimmed = line.trim()
    if trimmed == "" {
      continue
    }
    let parsed = @json.parse(trimmed) catch { _ => continue }
    match parsed {
      Object(map) =>
        match map.get("seq") {
          Some(Number(value, ..)) => seq = value.to_int()
          _ => ()
        }
      _ => ()
    }
  }
  seq + 1
}

///|
/// 追加一条审计事件（JSON 一行），自动带上 seq / prev_hash / hash。
pub async fn AuditLog::append(self : AuditLog, event : Json) -> Unit {
  let seq = next_seq(self.path)
  let prev = last_hash(self.path)
  let payload = event.stringify()
  let material = prev + "|" + seq.to_string() + "|" + payload
  let digest = sha256_hex_string(material)
  let record = Json::object({
    "seq": Json::number(seq.to_double()),
    "prev_hash": Json::string(prev),
    "hash": Json::string(digest),
    "event": event,
  })
  @fs.write_file(
    self.path,
    @utf8.encode(record.stringify() + "\n"),
    append=true,
    create_mode=@fs.CreateMode::OpenOrCreate,
    permission=384,
  )
}

///|
/// 读取全部审计事件（测试与诊断用）。
pub async fn AuditLog::read_all(self : AuditLog) -> String {
  let data = @fs.read_file(self.path)
  data.text()
}

///|
/// 校验审计链完整性：返回第一条损坏的行号（从 1 起），完整时返回 None。
pub async fn AuditLog::verify(self : AuditLog) -> Int32? {
  if !@fs.exists(self.path) {
    return None
  }
  let text = @fs.read_file(self.path).text()
  let lines = text.split("\n")
  let mut expected_seq = 1
  let mut prev = ""
  let mut index = 0
  for line in lines {
    index = index + 1
    let trimmed = line.trim()
    if trimmed == "" {
      continue
    }
    let parsed = @json.parse(trimmed) catch { _ => return Some(index) }
    let map = match parsed {
      Object(map) => map
      _ => return Some(index)
    }
    let seq = match map.get("seq") {
      Some(Number(value, ..)) => value.to_int()
      _ => return Some(index)
    }
    if seq != expected_seq {
      return Some(index)
    }
    let stored_prev = match map.get("prev_hash") {
      Some(String(value)) => value
      _ => return Some(index)
    }
    if stored_prev != prev {
      return Some(index)
    }
    let stored_hash = match map.get("hash") {
      Some(String(value)) => value
      _ => return Some(index)
    }
    let payload = match map.get("event") {
      Some(value) => value.stringify()
      None => return Some(index)
    }
    let material = prev + "|" + seq.to_string() + "|" + payload
    if sha256_hex_string(material) != stored_hash {
      return Some(index)
    }
    prev = stored_hash
    expected_seq = expected_seq + 1
  }
  None
}
