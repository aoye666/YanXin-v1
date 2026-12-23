///|
/// CLI 审计：事件形状、追加链路完整性与参数脱敏。
async test "append_cli_audit：cli.<cmd>、时间、结果与脱敏" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-audit-")
  append_cli_audit(
    root,
    "channel",
    [
      "yanxin",
      "channel",
      "qq",
      "--app-id",
      "123",
      "--app-secret",
      "s3cret",
      "--account",
      "qq-main",
    ],
    true,
    detail="qq account=qq-main",
  )
  append_cli_audit(
    root,
    "channel",
    ["yanxin", "channel", "off", "--account", "qq-main"],
    false,
    detail="停用失败",
  )
  let log = @audit.AuditLog::new(root + "/audit.jsonl")
  let text = @audit.AuditLog::read_all(log) catch { _ => "" }
  assert_true(text.contains("\"event\":\"cli.channel\""))
  assert_true(text.contains("\"result\":\"ok\""))
  assert_true(text.contains("\"result\":\"error\""))
  assert_true(text.contains("\"at_ms\":"))
  assert_true(text.contains("\"ok\":false"))
  assert_false(text.contains("s3cret"))
  assert_true(text.contains("--app-secret"))
  assert_true(text.contains("\"***\""))
  let corrupt = @audit.AuditLog::verify(log) catch { _ => Some(-1) }
  match corrupt {
    None => ()
    Some(line) => fail("审计链应完整，损坏行：" + line.to_string())
  }
  @fs.rmdir(root, recursive=true)
}

///|
test "redact_cli_args：敏感开关的值不进摘要" {
  let redacted = redact_cli_args([
    "--data-dir",
    "/tmp/x",
    "--app-secret",
    "s3cret",
    "--password=hunter2",
    "--token",
    "tok",
    "--key",
    "k",
    "--name",
    "keep",
  ])
  let joined = redacted.join(" ")
  assert_true(joined.contains("--data-dir /tmp/x"))
  assert_true(joined.contains("--app-secret ***"))
  assert_true(joined.contains("--password=***"))
  assert_true(joined.contains("--token ***"))
  assert_true(joined.contains("--key ***"))
  assert_true(joined.contains("--name keep"))
  assert_false(joined.contains("s3cret"))
  assert_false(joined.contains("hunter2"))
  assert_false(redacted.contains("tok"))
  assert_false(redacted.contains("k"))
}

///|
test "cli_audit_event：event 固定为 cli.<command>" {
  let event = cli_audit_event(
    "init",
    ["--data-dir", "/tmp/x", "--app-secret", "s3cret"],
    true,
    "done",
  ).stringify()
  assert_true(event.contains("\"event\":\"cli.init\""))
  assert_true(event.contains("\"command\":\"init\""))
  assert_true(event.contains("\"result\":\"ok\""))
  assert_true(event.contains("\"args\":[\"--data-dir\",\"/tmp/x\",\"--app-secret\",\"***\"]"))
  assert_false(event.contains("s3cret"))
}
