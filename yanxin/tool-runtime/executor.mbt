///|
/// 工具执行的缺省超时（毫秒）。
pub const DEFAULT_TOOL_TIMEOUT_MS : Int32 = 30_000

///|
/// 工具结果的缺省 token 上限（与 `agent-engine` 的工具结果截断同一量纲）。
///
/// 32k 英文字符 ≈ 8k token；中文按 1 字 ≈ 1 token 估算（`@llm-gateway.estimate_tokens`）。
pub const DEFAULT_MAX_RESULT_TOKENS : Int32 = 8_000

///|
/// 兼容旧调用点的字符上限（32k 字符）；内部折算成 token 后交给
/// `@agent-engine.truncate_tool_result`。
pub const DEFAULT_MAX_RESULT_CHARS : Int32 = 32_000

///|
/// 字符上限折算 token 上限（保守按 4 字符 ≈ 1 token，正整数）。
pub fn chars_to_tokens(chars : Int32) -> Int32 {
  let value = chars / 4
  if value <= 0 { 1 } else { value }
}

///|
/// 审批回调：`(tool_name, risk) -> 是否放行`（旧入口，保留兼容）。
///
/// 新的 spec 对齐入口 `execute_gated` 直接收 `@agent-engine.ApprovalGate`；
/// 本回调留给既有调用点（如 `web-console` 的 `registered_of_tool`）。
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
/// 统一审计事件构造（只记元数据，不落参数与结果正文）。
async fn emit_tool_audit(
  sink : AuditSink,
  tool_name : String,
  risk : String,
  decision : String,
  ok : Bool,
  duration_ms : Double,
  error? : String,
  truncated? : Bool,
) -> Unit noraise {
  let fields : Map[String, Json] = Map([
    ("event", Json::string("tool_call")),
    ("tool", Json::string(tool_name)),
    ("risk", Json::string(risk)),
    ("decision", Json::string(decision)),
    ("ok", Json::boolean(ok)),
    ("duration_ms", Json::number(duration_ms)),
    ("at_ms", Json::number(@env.now().to_double())),
  ])
  match error {
    Some(message) => fields["error"] = Json::string(message)
    None => ()
  }
  match truncated {
    Some(value) => fields["truncated"] = Json::boolean(value)
    None => ()
  }
  emit_audit(sink, Json::object(fields))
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
///   max_result_tokens~ = 8_000,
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
  max_result_tokens~ : Int32 = DEFAULT_MAX_RESULT_TOKENS,
  timeout_ms~ : Int32 = DEFAULT_TOOL_TIMEOUT_MS,
) -> Json raise ToolError {
  execute(
    registry,
    tool_name,
    args,
    approve,
    max_result_chars~,
    max_result_tokens~,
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
/// `tool-runtime` 的风险等级 → `agent-engine` 的风险等级。
pub fn engine_risk(risk : Risk) -> @agent-engine.Risk {
  match risk {
    Read => @agent-engine.Read
    Write => @agent-engine.Write
    Dangerous => @agent-engine.Dangerous
  }
}

///|
/// 沙箱校验要检查的路径参数键（与内置 fs / shell 工具的参数名对齐）。
let path_arg_keys : Array[String] = [
  "path", "cwd", "dir", "file", "dest", "src", "target_path", "output_path",
]

///|
/// 执行前的沙箱校验：参数中所有路径字段必须落在 `workspace` 内。
///
/// `Sandbox::resolve` 用 `realpath` 校验，既挡 `../` 也挡符号链接逃逸。
/// URL 形式（`http://` / `https://`）与空串跳过，避免把远程地址当本地路径。
pub async fn sandbox_check_args(
  sandbox : Sandbox,
  args : Json,
) -> Unit raise SandboxError {
  let fields = match args {
    Object(map) => map
    _ => return
  }
  for key in path_arg_keys {
    match fields.get(key) {
      Some(String(path)) => {
        if !(path == "" || path.has_prefix("http://") || path.has_prefix("https://")) {
          let _ = sandbox.resolve(path) catch {
            SandboxError::SandboxError(message~) =>
              raise SandboxError::SandboxError(
                message="参数 \{key} 越界：\{message}",
              )
          }
        }
      }
      _ => ()
    }
  }
}

///|
/// 统一执行流程：`查工具 → 审批门判定 → 沙箱校验 → 执行 → 截断 → 审计`。
///
/// 与 `SPEC-tool-runtime.md` 的 `execute` 签名对齐，直接消费
/// `@agent-engine.ApprovalGate` 与 `workspace`：
/// - `gate.decide` 返回 `Allow` 才放行，`NeedsApproval` / `Deny` 都拒绝执行
///   （没有用户确认通道时不能把「待确认」当作放行）；
/// - 沙箱校验先 `Sandbox::new(workspace)`，再对参数里的路径字段做 `realpath` 校验；
/// - 结果截断复用 `@agent-engine.truncate_tool_result`（按 token）。
async fn execute_core(
  registry : ToolRegistry,
  tool_name : String,
  args : Json,
  max_result_tokens : Int32,
  timeout_ms : Int32,
  audit_fn : AuditSink,
  approve~ : Approver? = None,
  gate~ : @agent-engine.ApprovalGate? = None,
  workspace~ : String? = None,
) -> Json raise ToolError {
  let started = @env.now()
  let duration = fn() { (@env.now() - started).to_double() }
  let tool = match registry.get(tool_name) {
    Some(value) => value
    None => {
      emit_tool_audit(
        audit_fn,
        tool_name,
        "unknown",
        "unknown",
        false,
        duration(),
        error="unknown_tool",
      )
      raise tool_error("未知工具：\{tool_name}")
    }
  }
  let risk_name = tool.risk().to_string()
  match approve {
    Some(check) =>
      if !check(tool.name(), tool.risk()) {
        emit_tool_audit(
          audit_fn,
          tool_name,
          risk_name,
          "deny",
          false,
          duration(),
          error="permission_denied",
        )
        raise tool_error("permission_denied：工具 \{tool_name} 未获批准")
      }
    None => ()
  }
  match gate {
    Some(approval_gate) => {
      let decision = approval_gate.decide(
        engine_risk(tool.risk()),
        tool.name(),
      )
      match decision {
        @agent-engine.Allow => ()
        @agent-engine.NeedsApproval(_) => {
          emit_tool_audit(
            audit_fn,
            tool_name,
            risk_name,
            "needs_approval",
            false,
            duration(),
            error="needs_approval",
          )
          raise tool_error("needs_approval：工具 \{tool_name} 需要用户确认")
        }
        @agent-engine.Deny(reason) => {
          emit_tool_audit(
            audit_fn,
            tool_name,
            risk_name,
            "deny",
            false,
            duration(),
            error="permission_denied",
          )
          raise tool_error("permission_denied：\{reason}")
        }
      }
    }
    None => ()
  }
  match workspace {
    Some(ws) => {
      let sandbox = Sandbox::new(ws) catch {
        SandboxError::SandboxError(message~) => {
          emit_tool_audit(
            audit_fn,
            tool_name,
            risk_name,
            "allow",
            false,
            duration(),
            error="sandbox_violation",
          )
          raise tool_error("sandbox_violation：\{message}")
        }
      }
      sandbox_check_args(sandbox, args) catch {
        SandboxError::SandboxError(message~) => {
          emit_tool_audit(
            audit_fn,
            tool_name,
            risk_name,
            "allow",
            false,
            duration(),
            error="sandbox_violation",
          )
          raise tool_error("sandbox_violation：\{message}")
        }
      }
    }
    None => ()
  }
  let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
    tool.call(args) catch {
      _ => err_result("工具执行失败")
    }
  }) catch {
    _ => None
  }
  match outcome {
    None => {
      emit_tool_audit(
        audit_fn,
        tool_name,
        risk_name,
        "allow",
        false,
        duration(),
        error="timeout",
      )
      raise tool_error("工具超时（\{timeout_ms}ms）：\{tool_name}")
    }
    Some(result) => {
      let (truncated_value, was_truncated) = @agent-engine.truncate_tool_result(
        result,
        max_tokens=max_result_tokens,
      )
      emit_tool_audit(
        audit_fn,
        tool_name,
        risk_name,
        "allow",
        result_ok(result),
        duration(),
        truncated=was_truncated,
      )
      truncated_value
    }
  }
}

///|
/// spec 对齐的统一执行入口：`execute(registry, gate, tool_name, args, workspace)`。
///
/// 流程：`查工具 → 审批门判定 → 沙箱校验 → 执行 → 截断（按 token）→ 审计`。
/// 审计事件只带元数据（工具名、风险、耗时、是否截断、错误码），
/// 不落参数与结果正文。
pub async fn execute_gated(
  registry : ToolRegistry,
  gate : @agent-engine.ApprovalGate,
  tool_name : String,
  args : Json,
  workspace : String,
  max_result_tokens~ : Int32 = DEFAULT_MAX_RESULT_TOKENS,
  timeout_ms~ : Int32 = DEFAULT_TOOL_TIMEOUT_MS,
  audit? : AuditSink,
) -> Json raise ToolError {
  let audit_fn : AuditSink = match audit {
    Some(value) => value
    None => async fn(_event) { () }
  }
  execute_core(
    registry,
    tool_name,
    args,
    max_result_tokens,
    timeout_ms,
    audit_fn,
    gate=Some(gate),
    workspace=Some(workspace),
  )
}

///|
/// 统一执行入口（兼容旧调用点）：查工具 → 审批 → 执行（带超时）→ 截断 → 审计。
///
/// 截断已改为复用 `@agent-engine.truncate_tool_result`（按 token）：
/// 缺省约 8k token（≈ 32k 英文字符）；传 `max_result_chars` 时折算成
/// `chars / 4` 个 token，传 `max_result_tokens` 可直接按 token 设限。
///
/// 可选 `gate` / `workspace` 让旧调用点渐进迁移到 spec 签名：提供后会在
/// `approve` 之外追加审批门判定与沙箱路径校验，等价一次 `execute_gated`。
pub async fn execute(
  registry : ToolRegistry,
  tool_name : String,
  args : Json,
  approve : Approver,
  max_result_chars~ : Int32 = DEFAULT_MAX_RESULT_CHARS,
  max_result_tokens~ : Int32 = DEFAULT_MAX_RESULT_TOKENS,
  timeout_ms~ : Int32 = DEFAULT_TOOL_TIMEOUT_MS,
  audit? : AuditSink,
  gate? : @agent-engine.ApprovalGate,
  workspace? : String,
) -> Json raise ToolError {
  let audit_fn : AuditSink = match audit {
    Some(value) => value
    None => async fn(_event) { () }
  }
  let tokens = if max_result_chars == DEFAULT_MAX_RESULT_CHARS {
    max_result_tokens
  } else {
    chars_to_tokens(max_result_chars)
  }
  execute_core(
    registry,
    tool_name,
    args,
    tokens,
    timeout_ms,
    audit_fn,
    approve=Some(approve),
    gate=gate,
    workspace=workspace,
  )
}

///|
/// 结果截断兼容包装：把字符上限折算成 token 上限，委托
/// `@agent-engine.truncate_tool_result`。
///
/// 新代码请直接用 `@agent-engine.truncate_tool_result` 或 `execute_gated`
/// 的 `max_result_tokens` 参数。
pub fn truncate_json(value : Json, max_chars : Int32) -> Json {
  let (result, _truncated) = @agent-engine.truncate_tool_result(
    value,
    max_tokens=chars_to_tokens(max_chars),
  )
  result
}
