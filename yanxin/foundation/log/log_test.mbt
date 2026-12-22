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
/// F4：按天 14 天保留——超过 14 天的 `<base>.<day>[.<seq>].log` 被清理，
/// 未过期文件与其他模块的日志不动；写日志触发切文件时也会清理。
async test "文件 sink 清理超过 14 天的日志" {
  let dir = @fs.tmpdir(prefix="yanxin-core-log-retention-")
  let sink = @log.FileSink::new(dir, "app")
  let today = @env.now() / 86_400_000UL
  let old14 = dir + "/app." + (today - 14UL).to_string() + ".log"
  let keep13 = dir + "/app." + (today - 13UL).to_string() + ".log"
  let old20 = dir + "/app." + (today - 20UL).to_string() + ".01.log"
  let keep1 = dir + "/app." + (today - 1UL).to_string() + ".log"
  let other = dir + "/other." + (today - 30UL).to_string() + ".log"
  for path in [old14, keep13, old20, keep1, other] {
    @fs.write_file(
      path,
      @utf8.encode("x"),
      create_mode=@fs.CreateMode::CreateOrTruncate,
    ) catch {
      _ => ()
    }
  }
  sink.cleanup()
  assert_false(@fs.exists(old14))
  assert_false(@fs.exists(old20))
  assert_true(@fs.exists(keep13))
  assert_true(@fs.exists(keep1))
  assert_true(@fs.exists(other))
  // 写日志触发 rotate 时也清理
  @fs.write_file(
    old14,
    @utf8.encode("old"),
    create_mode=@fs.CreateMode::CreateOrTruncate,
  ) catch {
    _ => ()
  }
  let logger = @log.Logger::new("retention", sink=@log.File(sink))
  logger.info("core", "hello")
  assert_false(@fs.exists(old14))
  assert_true(@fs.exists(sink.current_path()))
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
