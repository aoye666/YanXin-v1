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
/// `{tool, risk, ok, duration_ms, truncated?, error?}`。
/// 调用方通常把它接到 `foundation/audit` 的 append-only 日志。
pub type AuditSink = (Json) -> Unit

///|
/// 审计回调失败不影响工具执行（审计是旁路证据链）。
fn emit_audit(sink : AuditSink, event : Json) -> Unit {
  sink(event) catch {
    _ => ()
  }
}

///|
/// 统一执行入口：查工具 → 审批 → 执行（带超时）→ 截断 → 审计。
///
/// 截断规则：结果 JSON 文本超过 `max_result_chars`（默认 32k 字符）时，
/// 保留头部并标注 `{truncated: true, original_chars}`。
pub async fn execute(
  registry : ToolRegistry,
  tool_name : String,
  args : Json,
  approve : Approver,
  max_result_chars~ : Int32 = 32_000,
  timeout_ms~ : Int32 = 30_000,
  audit? : AuditSink,
) -> Json raise ToolError {
  let started = @env.now()
  let audit_fn : AuditSink = match audit {
    Some(value) => value
    None => fn(_event) { () }
  }
  let tool = match registry.get(tool_name) {
    Some(value) => value
    None => {
      emit_audit(
        audit_fn,
        Json::object({
          "tool": Json::string(tool_name),
          "risk": Json::string("unknown"),
          "ok": Json::boolean(false),
          "error": Json::string("unknown_tool"),
          "duration_ms": Json::number(0),
        }),
      )
      raise tool_error("未知工具：\{tool_name}")
    }
  }
  if !approve(tool.name(), tool.risk()) {
    emit_audit(
      audit_fn,
      Json::object({
        "tool": Json::string(tool_name),
        "risk": Json::string(tool.risk().to_string()),
        "ok": Json::boolean(false),
        "error": Json::string("permission_denied"),
        "duration_ms": Json::number((@env.now() - started).to_double()),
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
          "tool": Json::string(tool_name),
          "risk": Json::string(tool.risk().to_string()),
          "ok": Json::boolean(false),
          "error": Json::string("timeout"),
          "duration_ms": duration,
        }),
      )
      raise tool_error("工具超时（\{timeout_ms}ms）：\{tool_name}")
    }
    Some(result) => {
      let original = result.stringify()
      let truncated = original.length() > max_result_chars
      let final = truncate_json(result, max_result_chars)
      let ok = !original.contains("\"ok\":false")
      emit_audit(
        audit_fn,
        Json::object({
          "tool": Json::string(tool_name),
          "risk": Json::string(tool.risk().to_string()),
          "ok": Json::boolean(ok),
          "truncated": Json::boolean(truncated),
          "duration_ms": duration,
        }),
      )
      final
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
