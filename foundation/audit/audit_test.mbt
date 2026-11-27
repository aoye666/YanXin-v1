///|
async test "审计日志只追加并带哈希链" {
  let dir = @fs.tmpdir(prefix="yanxin-audit-")
  let path = dir + "/audit.jsonl"
  let log = @audit.AuditLog::new(path)
  @audit.AuditLog::append(log, Json::object({ "event": Json::string("a") }))
  @audit.AuditLog::append(log, Json::object({ "event": Json::string("b") }))
  let text = @audit.AuditLog::read_all(log)
  assert_true(text.contains("\"a\""))
  assert_true(text.contains("\"b\""))
  assert_true(text.contains("\"hash\""))
  assert_eq(@audit.AuditLog::verify(log), None)
  @fs.rmdir(dir, recursive=true)
}

///|
async test "审计链可检测篡改" {
  let dir = @fs.tmpdir(prefix="yanxin-audit-tamper-")
  let path = dir + "/audit.jsonl"
  let log = @audit.AuditLog::new(path)
  @audit.AuditLog::append(log, Json::object({ "event": Json::string("first") }))
  @audit.AuditLog::append(
    log,
    Json::object({ "event": Json::string("second") }),
  )
  let original = @audit.AuditLog::read_all(log)
  let tampered = original.replace_all(old="second", new="tampered")
  @fs.write_file(
    path,
    @utf8.encode(tampered),
    create_mode=@fs.CreateMode::CreateOrTruncate,
  )
  assert_eq(@audit.AuditLog::verify(log), Some(2))
  @fs.rmdir(dir, recursive=true)
}

///|
test "sha256 已知向量" {
  assert_eq(
    @audit.sha256_hex_string("abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    @audit.sha256_hex_string(""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
}
