///|
/// 一次工具调用的结果与审计所需信息。
///
/// 把「审批判定 → 执行 → 是否失败」收成一份结构，`run_once` / `run_stream`
/// 共用，避免两处各自复制判定逻辑（也就不会一处接了审计、一处没接）。
priv struct ToolInvocation {
  risk : Risk
  decision : String
  ok : Bool
  error : String
  output : Json
  duration_ms : Int32
}

///|
/// 从某个起点到现在经过的毫秒数（时钟回拨按 0 处理）。
fn elapsed_ms(started : UInt64) -> Int32 {
  let finished = @env.now()
  if finished > started {
    (finished - started).to_int()
  } else {
    0
  }
}

///|
/// 调一次工具：过审批门 → 执行 → 返回结构化结果。
///
/// 审批门的 `NeedsApproval` 不会真的执行工具；这里只把结果包成模型能读的
/// JSON，执行与否、为什么没执行都留在 `ToolInvocation` 里给审计用。
async fn invoke_tool(
  gate : ApprovalGate,
  tool : RegisteredTool,
  arguments : Json,
) -> ToolInvocation noraise {
  let started = @env.now()
  match gate.decide(tool.risk, tool.name) {
    Allow => {
      let output = (tool.handler)(arguments) catch {
        _ => {
          return {
            risk: tool.risk,
            decision: "allow",
            ok: false,
            error: "handler_failed",
            output: Json::object({
              "error": Json::string("工具执行失败：" + tool.name),
            }),
            duration_ms: elapsed_ms(started),
          }
        }
      }
      {
        risk: tool.risk,
        decision: "allow",
        ok: true,
        error: "",
        output,
        duration_ms: elapsed_ms(started),
      }
    }
    NeedsApproval(reason) =>
      {
        risk: tool.risk,
        decision: "needs_approval",
        ok: false,
        error: reason,
        output: Json::object({
          "error": Json::string(
            "审批门拦截：该操作需要用户确认（" +
            reason +
            "），本轮未执行",
          ),
          "needs_approval": Json::boolean(true),
        }),
        duration_ms: elapsed_ms(started),
      }
    Deny(reason) =>
      {
        risk: tool.risk,
        decision: "deny",
        ok: false,
        error: reason,
        output: Json::object({
          "error": Json::string(reason),
          "denied": Json::boolean(true),
        }),
        duration_ms: elapsed_ms(started),
      }
  }
}

///|
/// 该风险等级的工具调用是否必须进审计。
///
/// spec：shell / 文件写 / 网络（`Write` 与 `Dangerous`）都要过审批门并留审计；
/// 纯读工具不写，避免检索类调用把审计日志淹掉。
fn needs_audit(risk : Risk) -> Bool {
  match risk {
    Read => false
    Write | Dangerous => true
  }
}

///|
/// 审计里只留参数摘要：不落完整参数正文（可能是整段 prompt / 文件内容）。
fn audit_preview(text : String, limit : Int32) -> String {
  if text.length() <= limit {
    return text
  }
  let preview = StringBuilder()
  let mut count = 0
  for ch in text {
    if count >= limit {
      break
    }
    preview.write_char(ch)
    count = count + 1
  }
  preview.write_string("…[truncated]")
  preview.to_string()
}

///|
/// 写一条工具调用审计事件；`audit` 为 None 时静默跳过。
///
/// 事件形状与 `tool-runtime` 对齐：`tool / risk / ok / error / duration_ms`
/// 再加 agent / session 归属与审批决定，方便按会话回放。
/// 审计写失败不影响对话（旁路证据链）。
async fn audit_tool_call(
  audit : @audit.AuditLog?,
  agent : Agent,
  session : Session,
  name : String,
  arguments : Json,
  invocation : ToolInvocation,
  truncated : Bool,
) -> Unit noraise {
  match audit {
    Some(log) => {
      if !needs_audit(invocation.risk) {
        return
      }
      let args_text = arguments.stringify()
      @audit.AuditLog::append(
        log,
        Json::object({
          "event": Json::string("tool_call"),
          "agent_id": Json::string(agent.id()),
          "session_id": Json::string(session.id()),
          "tool": Json::string(name),
          "risk": Json::string(invocation.risk.to_string()),
          "decision": Json::string(invocation.decision),
          "ok": Json::boolean(invocation.ok),
          "error": Json::string(invocation.error),
          "truncated": Json::boolean(truncated),
          "duration_ms": Json::number(invocation.duration_ms.to_double()),
          "arguments_chars": Json::number(args_text.length().to_double()),
          "arguments_preview": Json::string(audit_preview(args_text, 120)),
          "at_ms": Json::number(@env.now().to_double()),
        }),
      ) catch {
        _ => ()
      }
    }
    None => ()
  }
}

///|
/// 写一条 Agent 循环日志（经 `foundation/log`）。
///
/// 只记元数据（session / agent / 工具名 / 计数 / 耗时 / 状态码），**不记**
/// prompt、消息正文、工具结果正文与密钥；`metadata` 还会再过一遍
/// `redact_json`，即使上层手滑塞了敏感键也不会落盘。
async fn log_loop(
  logger : @log.Logger?,
  level : @log.LogLevel,
  event : String,
  message : String,
  metadata : Json,
) -> Unit noraise {
  match logger {
    Some(logger) => {
      logger.log(
        level,
        "agent-engine",
        message,
        category="agent",
        event~,
        metadata=@log.redact_json(metadata),
      ) catch {
        _ => ()
      }
    }
    None => ()
  }
}

///|
/// 把一次模型调用记进 `llm_usage`（经 llm-gateway 的 `record_usage`）。
///
/// 写失败静默跳过：用量观测断掉不该让对话失败。`task_id` 当前为空（循环
/// 还没有任务上下文；任务级归属由调用方另行补）。
fn record_llm_call(
  db : @storage.Db,
  agent : Agent,
  provider : String,
  model : String,
  input_tokens : Int32,
  output_tokens : Int32,
  started_ms : UInt64,
  status : String,
  error_code : String,
) -> Unit {
  let finished = @env.now()
  let duration = if finished > started_ms {
    (finished - started_ms).to_int()
  } else {
    0
  }
  @llm-gateway.record_usage(db, {
    at_ms: started_ms.reinterpret_as_int64(),
    agent_id: agent.id(),
    task_id: "",
    provider,
    model,
    input_tokens,
    output_tokens,
    duration_ms: duration,
    status,
    error_code,
  }) catch {
    _ => ()
  }
}

///|
/// 估算一次请求的 prompt token（消息 + 工具定义）。
///
/// 流式路径拿不到上游 usage，只能用这个近似值记 usage；非流式路径用
/// `ChatResult` 里的真实 usage，不走这里。
fn estimate_request_tokens(
  messages : Array[Json],
  tools : Array[Json],
) -> Int32 {
  let mut total = 0
  for message in messages {
    total = total + @llm-gateway.estimate_tokens(message.stringify())
  }
  for tool in tools {
    total = total + @llm-gateway.estimate_tokens(tool.stringify())
  }
  total
}

///|
/// 别名路由的首个候选（provider, model）。
///
/// 流式 API 不返回实际命中的 provider；这里取路由的第一候选做归属，
/// 解析失败时退化成 `("", alias)`（仍然写 usage，至少能按别名聚合）。
fn first_route_target(
  config : @llm-gateway.GatewayConfig,
  alias_name : String,
) -> (String, String) {
  let route = @llm-gateway.resolve_route(config, alias_name) catch {
    _ => return ("", alias_name)
  }
  let candidates = route.candidates
  if candidates.length() == 0 {
    return ("", alias_name)
  }
  let (provider, model) = candidates[0]
  (provider, model)
}
