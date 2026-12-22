///|
/// 工具执行的缺省超时（毫秒）。
pub const DEFAULT_TOOL_TIMEOUT_MS : Int32 = 30_000

///|
/// 工具结果的缺省截断长度（字符）。
pub const DEFAULT_MAX_RESULT_CHARS : Int32 = 32_000

///|
/// 审批回调：`(tool_name, risk) -> 是否放行`。
///
/// `tool-runtime` 不直接依赖 `agent-engine` 的 `ApprovalGate`（避免循环依赖），
/// 由调用方把审批门包成这个回调；这样 `tool-runtime` 可以独立测试。
pub type Approver = (String, Risk) -> Bool

///|
/// 审计回调：每次工具执行结束（成功 / 拒绝 / 超时 / 失败）都会收到一条事件。
///
/// 事件结构：
/// `{event:"tool_call", tool, risk, decision, ok, truncated?, duration_ms, error?, at_ms}`。
/// 与 `agent-engine` 的工具调用审计字段对齐，便于按会话回放。
/// 回调是 async 的——生产接线写 `foundation/audit` 的哈希链日志
/// （`AuditLog::append` 是 async），`audit_sink` 给出了现成适配。
pub type AuditSink = async (Json) -> Unit

///|
/// 审计回调失败不影响工具执行（审计是旁路证据链）。
async fn emit_audit(sink : AuditSink, event : Json) -> Unit noraise {
  sink(event) catch {
    _ => ()
  }
}

///|
/// 同一审计日志文件共用的追加锁。
///
/// `AuditLog::append` 是「读尾部哈希 → 追加一行」的 read-modify-write，
/// 并发执行会交错写出断链；这里按日志路径串行化，`execute_audited` 每次
/// 新建 sink 也不会绕开这把锁。
let audit_locks : Map[String, @async.Mutex] = Map([])

///|
fn audit_lock_for(path : String) -> @async.Mutex {
  match audit_locks.get(path) {
    Some(lock) => lock
    None => {
      let lock = @async.Mutex::Mutex()
      audit_locks[path] = lock
      lock
    }
  }
}

///|
/// 把 `foundation/audit` 的哈希链审计日志适配成工具执行的审计 sink。
///
/// 用法：
/// `@tool-runtime.execute(..., audit=@tool-runtime.audit_sink(audit_log))`。
pub fn audit_sink(log : @audit.AuditLog) -> AuditSink {
  let lock = audit_lock_for(log.path())
  async fn(event) {
    lock.acquire()
    defer lock.release()
    log.append(event)
  }
}

///|
/// 生产便捷入口：执行一次工具并自动把审计事件写进 `foundation/audit`。
///
/// 签名（web-console 下一轮接线用）：
/// ```
/// execute_audited(
///   registry : ToolRegistry,
///   tool_name : String,
///   args : Json,
///   approve : Approver,          // 把 @agent-engine.ApprovalGate::decide 包进来
///   audit_log : @audit.AuditLog, // app.data_dir + "/audit.jsonl"
///   max_result_chars~ = 32_000,
///   timeout_ms~ = 30_000,
/// ) -> Json raise ToolError
/// ```
///
/// 失败（未知工具 / 审批拒绝 / 超时）同样记一条审计再抛 `ToolError`。
pub async fn execute_audited(
  registry : ToolRegistry,
  tool_name : String,
  args : Json,
  approve : Approver,
  audit_log : @audit.AuditLog,
  max_result_chars~ : Int32 = DEFAULT_MAX_RESULT_CHARS,
  timeout_ms~ : Int32 = DEFAULT_TOOL_TIMEOUT_MS,
) -> Json raise ToolError {
  execute(
    registry,
    tool_name,
    args,
    approve,
    max_result_chars~,
    timeout_ms~,
    audit=audit_sink(audit_log),
  )
}

///|
/// 结果里的 `ok` 标记（工具约定成功结果带 `ok:true`，失败带 `ok:false`）。
fn result_ok(result : Json) -> Bool {
  match result {
    Object(map) =>
      match map.get("ok") {
        Some(False) => false
        _ => true
      }
    _ => true
  }
}

///|
/// 统一执行入口：查工具 → 审批 → 执行（带超时）→ 截断 → 审计。
///
/// 截断规则：结果 JSON 文本超过 `max_result_chars`（默认 32k 字符）时，
/// 保留头部并标注 `{truncated: true, original_chars}`。
///
/// 审计事件只带元数据（工具名、风险、耗时、是否截断、错误码），
/// 不落参数与结果正文。
pub async fn execute(
  registry : ToolRegistry,
  tool_name : String,
  args : Json,
  approve : Approver,
  max_result_chars~ : Int32 = DEFAULT_MAX_RESULT_CHARS,
  timeout_ms~ : Int32 = DEFAULT_TOOL_TIMEOUT_MS,
  audit? : AuditSink,
) -> Json raise ToolError {
  let started = @env.now()
  let audit_fn : AuditSink = match audit {
    Some(value) => value
    None => async fn(_event) { () }
  }
  let tool = match registry.get(tool_name) {
    Some(value) => value
    None => {
      emit_audit(
        audit_fn,
        Json::object({
          "event": Json::string("tool_call"),
          "tool": Json::string(tool_name),
          "risk": Json::string("unknown"),
          "decision": Json::string("unknown"),
          "ok": Json::boolean(false),
          "error": Json::string("unknown_tool"),
          "duration_ms": Json::number((@env.now() - started).to_double()),
          "at_ms": Json::number(@env.now().to_double()),
        }),
      )
      raise tool_error("未知工具：\{tool_name}")
    }
  }
  if !approve(tool.name(), tool.risk()) {
    emit_audit(
      audit_fn,
      Json::object({
        "event": Json::string("tool_call"),
        "tool": Json::string(tool_name),
        "risk": Json::string(tool.risk().to_string()),
        "decision": Json::string("deny"),
        "ok": Json::boolean(false),
        "error": Json::string("permission_denied"),
        "duration_ms": Json::number((@env.now() - started).to_double()),
        "at_ms": Json::number(@env.now().to_double()),
      }),
    )
    raise tool_error("permission_denied：工具 \{tool_name} 未获批准")
  }
  let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
    tool.call(args) catch {
      _ => err_result("工具执行失败")
    }
  }) catch {
    _ => None
  }
  let duration = Json::number((@env.now() - started).to_double())
  match outcome {
    None => {
      emit_audit(
        audit_fn,
        Json::object({
          "event": Json::string("tool_call"),
          "tool": Json::string(tool_name),
          "risk": Json::string(tool.risk().to_string()),
          "decision": Json::string("allow"),
          "ok": Json::boolean(false),
          "error": Json::string("timeout"),
          "duration_ms": duration,
          "at_ms": Json::number(@env.now().to_double()),
        }),
      )
      raise tool_error("工具超时（\{timeout_ms}ms）：\{tool_name}")
    }
    Some(result) => {
      let original = result.stringify()
      let truncated = original.length() > max_result_chars
      let truncated_value = truncate_json(result, max_result_chars)
      let ok = result_ok(result)
      emit_audit(
        audit_fn,
        Json::object({
          "event": Json::string("tool_call"),
          "tool": Json::string(tool_name),
          "risk": Json::string(tool.risk().to_string()),
          "decision": Json::string("allow"),
          "ok": Json::boolean(ok),
          "truncated": Json::boolean(truncated),
          "duration_ms": duration,
          "at_ms": Json::number(@env.now().to_double()),
        }),
      )
      truncated_value
    }
  }
}

///|
/// 结果截断（结构化成 `{truncated, original_chars, preview}`）。
pub fn truncate_json(value : Json, max_chars : Int32) -> Json {
  let text = value.stringify()
  if text.length() <= max_chars {
    return value
  }
  let preview = StringBuilder()
  let mut count = 0
  for ch in text {
    if count >= max_chars {
      break
    }
    preview.write_char(ch)
    count = count + 1
  }
  Json::object({
    "truncated": Json::boolean(true),
    "original_chars": Json::number(text.length().to_double()),
    "preview": Json::string(preview.to_string()),
  })
}
