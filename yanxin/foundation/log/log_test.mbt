///|
async test "日志级别与模块过滤" {
  let memory = @log.MemorySink::new()
  let logger = @log.Logger::new("test", sink=@log.Memory(memory))
  logger.debug("core", "dropped")
  logger.info("core", "kept")
  let lines = memory.lines()
  assert_eq(lines.length(), 1)
  assert_true(lines[0].contains("\"level\":\"INFO\""))
  assert_true(lines[0].contains("\"module\":\"core\""))
}

///|
async test "模块级别覆盖全局级别" {
  let memory = @log.MemorySink::new()
  let logger = @log.Logger::new("test", sink=@log.Memory(memory))
  logger.set_module_level("quiet", Error)
  logger.info("quiet", "dropped")
  logger.error("quiet", "kept")
  let lines = memory.lines()
  assert_eq(lines.length(), 1)
  assert_true(lines[0].contains("\"level\":\"ERROR\""))
}

///|
async test "文件 sink 按大小轮转" {
  let dir = @fs.tmpdir(prefix="yanxin-log-")
  let sink = @log.FileSink::new(dir, "app", max_bytes=80)
  let logger = @log.Logger::new("test", sink=@log.File(sink))
  logger.info("core", "1234567890123456789012345678901234567890")
  logger.info("core", "1234567890123456789012345678901234567890")
  logger.info("core", "1234567890123456789012345678901234567890")
  let first = sink.current_path()
  assert_true(first != "")
  assert_true(@fs.exists(first))
  let files = @fs.readdir(dir)
  assert_true(files.length() >= 2)
  @fs.rmdir(dir, recursive=true)
}

///|
test "JSON 脱敏隐藏敏感键" {
  let payload = Json::object({
    "api_key": Json::string("sk-real-secret"),
    "nested": Json::object({ "password": Json::string("hunter2") }),
    "items": Json::array([Json::object({ "token": Json::string("t0ken") })]),
    "safe": Json::string("visible"),
  })
  let masked = @log.redact_json(payload)
  let text = masked.stringify()
  assert_false(text.contains("sk-real-secret"))
  assert_false(text.contains("hunter2"))
  assert_false(text.contains("t0ken"))
  assert_true(text.contains("visible"))
}

///|
test "文本脱敏隐藏常见凭据" {
  let text = "key=sk-abcdef123456 token=Bearer abcdef123456 done"
  let masked = @log.redact_text(text)
  assert_false(masked.contains("sk-abcdef123456"))
  assert_false(masked.contains("Bearer abcdef123456"))
  assert_true(masked.contains("done"))
}
