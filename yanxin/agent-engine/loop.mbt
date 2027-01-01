///|
/// Agent 循环错误。
pub(all) suberror AgentLoopError {
  AgentLoopError(message~ : String)
}

///|
fn loop_error(message : String) -> AgentLoopError {
  AgentLoopError::AgentLoopError(message~)
}

///|
/// 错误文案（供上层把失败原因透给用户 / 日志）。
pub fn AgentLoopError::message(self : AgentLoopError) -> String {
  match self {
    AgentLoopError(message~) => message
  }
}

///|
/// 工具执行器：输入参数（JSON），返回结果（JSON）。
/// 用 async 是为了让 MCP（子进程 / HTTP）与 A2A（远程 Agent）这类需要网络或
/// 进程 IO 的工具能直接注册进来；纯计算工具写普通闭包即可，调用处无差别。
pub type ToolHandler = async (Json) -> Json

///|
/// 一个已注册的工具。
pub struct RegisteredTool {
  name : String
  description : String
  risk : Risk
  handler : ToolHandler
  /// 参数 JSON Schema（字符串形式，原样发给模型）；缺省为空对象。
  parameters : String
}

///|
pub fn RegisteredTool::new(
  name : String,
  description : String,
  risk : Risk,
  handler : ToolHandler,
  parameters~ : String = "{}",
) -> RegisteredTool {
  { name, description, risk, handler, parameters, }
}

///|
pub fn RegisteredTool::name(self : RegisteredTool) -> String {
  self.name
}

///|
pub fn RegisteredTool::risk(self : RegisteredTool) -> Risk {
  self.risk
}

///|
/// 循环配置。
pub struct LoopConfig {
  model_alias : String
  budget_tokens : Int32
  max_turns : Int32
  /// 非空时直接用「上游 + 模型」，不经过别名路由（控制台模型选择器用）。
  provider_name : String
  model_name : String
  /// 单个工具结果保留的最大 token 数；`<= 0` 表示不截断。
  tool_result_max_tokens : Int32
  /// 自动摘要压缩阈值（历史 token 估算）：超过就压缩旧消息。
  /// `0` = 关闭；`< 0` = 跟随 `budget_tokens`（默认：超预算才触发）。
  compress_threshold_tokens : Int32
  /// 压缩时保留不摘要的最近消息条数。
  keep_recent_messages : Int32
  /// 采样温度；`None` 表示完全不传 temperature 参数（跟随模型默认）。
  temperature : Double?
}

///|
pub fn LoopConfig::new(model_alias : String) -> LoopConfig {
  {
    model_alias,
    budget_tokens: 8192,
    // 多轮工具任务（查网页、装 skill）8 轮很容易耗尽；给到 120 轮。
    max_turns: 120,
    provider_name: "",
    model_name: "",
    tool_result_max_tokens: 4096,
    compress_threshold_tokens: -1,
    keep_recent_messages: 6,
    temperature: None,
  }
}

///|
pub fn LoopConfig::with_temperature(
  self : LoopConfig,
  temperature : Double,
) -> LoopConfig {
  { ..self, temperature: Some(temperature), }
}

///|
/// 直接指定上游 + 模型（跳过别名）。
pub fn LoopConfig::with_provider(
  self : LoopConfig,
  provider_name : String,
  model_name : String,
) -> LoopConfig {
  { ..self, provider_name, model_name, }
}

///|
pub fn LoopConfig::with_budget(
  self : LoopConfig,
  budget_tokens : Int32,
) -> LoopConfig {
  { ..self, budget_tokens, }
}

///|
pub fn LoopConfig::with_max_turns(
  self : LoopConfig,
  max_turns : Int32,
) -> LoopConfig {
  { ..self, max_turns, }
}

///|
/// 单条工具结果的 token 上限（超过会被截断并标注 `[truncated]`）。
pub fn LoopConfig::with_tool_result_max_tokens(
  self : LoopConfig,
  tool_result_max_tokens : Int32,
) -> LoopConfig {
  { ..self, tool_result_max_tokens, }
}

///|
pub fn LoopConfig::tool_result_max_tokens(self : LoopConfig) -> Int32 {
  self.tool_result_max_tokens
}

///|
/// 打开 / 调整自动摘要压缩。
///
/// `threshold_tokens` 是历史 token 估算的触发线（`< 0` 跟随 `budget_tokens`，
/// `0` 关闭）；`keep_recent` 是压缩时保留原样的最近消息条数。
pub fn LoopConfig::with_compression(
  self : LoopConfig,
  threshold_tokens~ : Int32 = -1,
  keep_recent~ : Int32 = 6,
) -> LoopConfig {
  {
    ..self,
    compress_threshold_tokens: threshold_tokens,
    keep_recent_messages: if keep_recent < 0 {
      0
    } else {
      keep_recent
    },
  }
}

///|
/// 关闭自动摘要压缩（阈值置 0）。
pub fn LoopConfig::without_compression(self : LoopConfig) -> LoopConfig {
  { ..self, compress_threshold_tokens: 0, }
}

///|
/// 自动摘要压缩阈值（负数表示跟随预算）。
pub fn LoopConfig::compress_threshold_tokens(self : LoopConfig) -> Int32 {
  self.compress_threshold_tokens
}

///|
/// 一次循环的结果。
pub struct Reply {
  content : String
  tool_calls : Int32
  input_tokens : Int32
  output_tokens : Int32
  turns : Int32
}

///|
pub fn Reply::content(self : Reply) -> String {
  self.content
}

///|
pub fn Reply::tool_calls(self : Reply) -> Int32 {
  self.tool_calls
}

///|
pub fn Reply::input_tokens(self : Reply) -> Int32 {
  self.input_tokens
}

///|
pub fn Reply::output_tokens(self : Reply) -> Int32 {
  self.output_tokens
}

///|
pub fn Reply::turns(self : Reply) -> Int32 {
  self.turns
}

///|
/// 把 `Message` 转成 OpenAI chat 形状。
fn to_openai_message(message : Message) -> Json {
  let fields : Map[String, Json] = Map([
    ("role", Json::string(message.role.to_string())),
    ("content", Json::string(message.content)),
  ])
  if message.tool_calls.length() > 0 {
    fields["tool_calls"] = Json::array(message.tool_calls)
  }
  Json::object(fields)
}

///|
/// 从 OpenAI 的 `tool_calls[i]` 里取 `(id, name, arguments)`。
///
/// 形状：`{"id":"...","function":{"name":"...","arguments":"{...}"}}`。
pub fn parse_tool_call(
  call : Json,
) -> (String, String, Json) raise AgentLoopError {
  let map = match call {
    Object(map) => map
    _ => raise loop_error("tool_call 必须是对象")
  }
  let id = match map.get("id") {
    Some(String(value)) => value
    _ => "call"
  }
  let function = match map.get("function") {
    Some(Object(value)) => value
    _ => raise loop_error("tool_call 缺少 function")
  }
  let name = match function.get("name") {
    Some(String(value)) => value
    _ => raise loop_error("tool_call 缺少 function.name")
  }
  let arguments = match function.get("arguments") {
    Some(String(text)) => @json.parse(text) catch { _ => Json::null() }
    Some(value) => value
    None => Json::null()
  }
  (id, name, arguments)
}

///|
/// 估算一组消息的 token 总量。
fn estimate_history_tokens(messages : Array[Message]) -> Int32 {
  let mut total = 0
  for message in messages {
    total = total + estimate_message_tokens(message)
  }
  total
}

///|
/// 把 `(seq, message)` 列表摊平成消息数组（不经过压缩过滤）。
fn raw_messages(pairs : Array[(Int32, Message)]) -> Array[Message] {
  let out : Array[Message] = []
  for pair in pairs {
    out.push(pair.1)
  }
  out
}

///|
/// 自动摘要压缩：历史（生效摘要 + 仍可见的原始消息）的 token 估算超过阈值
/// 时，把最近 `keep_recent_messages` 条以外的旧消息交给 LLM 摘要，落一条
/// `compressions` 记录，之后这些原消息不再进上下文（但仍在 `messages` 表里，
/// 可查看、可 `Compression::revert` 回滚）。
///
/// 触发条件（`LoopConfig`）：
/// - `compress_threshold_tokens < 0`（默认）：阈值 = `budget_tokens`，即历史
///   超过本轮的 token 预算才压缩；`0` 关闭；正数就是显式阈值。
/// - 仍可见的消息数必须多于 `keep_recent_messages + 1`，否则没有可压的旧消息。
///
/// 任何一步失败都静默跳过（本轮照常对话）：压缩是上下文治理的优化，
/// 不该让一次对话因为摘要调用失败而失败。返回本轮新增的压缩记录数。
async fn maybe_compact(
  db : @storage.Db,
  gateway : @llm-gateway.GatewayConfig,
  key_lookup : (String) -> String,
  session : Session,
  config : LoopConfig,
  history : Array[(Int32, Message)],
  logger : @log.Logger?,
  strategy : &CompressionStrategy?,
) -> Int32 noraise {
  let threshold = if config.compress_threshold_tokens < 0 {
    config.budget_tokens
  } else {
    config.compress_threshold_tokens
  }
  if threshold <= 0 {
    return 0
  }
  let context_history = Compression::context_history(db, session.id(), history) catch {
    _ => return 0
  }
  let context_tokens = estimate_history_tokens(context_history)
  let visible = Compression::visible_pairs(db, session.id(), history) catch {
    _ => return 0
  }
  let keep = if config.keep_recent_messages > 0 {
    config.keep_recent_messages
  } else {
    0
  }
  // 压缩策略注入点：默认按阈值压旧消息；传入 `strategy~` 就由它决定。
  let strategy : &CompressionStrategy = match strategy {
    Some(value) => value
    None => default_compression_strategy()
  }
  let plan = strategy.plan(visible, context_tokens, threshold, keep)
  let plan = match plan {
    Some(value) => value
    None => return 0
  }
  let old = plan.messages
  let from_seq = plan.from_seq
  let to_seq = plan.to_seq
  let record = Compression::compress(
    db,
    gateway,
    key_lookup,
    session.id(),
    from_seq,
    to_seq,
    old,
    model_alias=config.model_alias,
    provider_name=config.provider_name,
    model_name=config.model_name,
  ) catch {
    error => {
      log_loop(
        logger,
        @log.Warn,
        "context_compact_failed",
        "自动摘要压缩失败，本轮不压缩",
        Json::object({
          "agent_id": Json::string(session.agent_id()),
          "session_id": Json::string(session.id()),
        }),
      )
      ignore(error)
      return 0
    }
  }
  log_loop(
    logger,
    @log.Info,
    "context_compressed",
    "自动摘要压缩",
    Json::object({
      "agent_id": Json::string(session.agent_id()),
      "session_id": Json::string(session.id()),
      "from_seq": Json::number(from_seq.to_double()),
      "to_seq": Json::number(to_seq.to_double()),
      "messages": Json::number(old.length().to_double()),
      "tokens_before": Json::number(record.tokens_before().to_double()),
      "tokens_after": Json::number(record.tokens_after().to_double()),
    }),
  )
  1
}

///|
/// 跑一次 Agent 循环：组装上下文 → 调模型 → 执行工具 → 落库。
///
/// 流程：
/// 1. 把用户输入落库；
/// 2. 组装上下文（人格 + 模式 + 相关记忆 + 历史，受预算裁剪）；
/// 3. 循环调模型：有 `tool_calls` 就逐个过审批门、执行、把结果落库；
/// 4. 没有工具调用时返回最终回复。
///
/// 审批门只做「放行 / 待批准 / 拒绝」判定，不执行操作；被拒绝的工具调用作为
/// 一条 `tool` 消息写回，模型能看到拒绝原因。
///
/// `memory` 由调用方（memory 模块 / 渠道层）召回后传入，作为 system 消息
/// 注入上下文；`audit` 传入时，Write / Dangerous 级别的工具调用会写审计。
pub async fn run_once(
  db : @storage.Db,
  gateway : @llm-gateway.GatewayConfig,
  key_lookup : (String) -> String,
  agent : Agent,
  session : Session,
  mode : Mode,
  gate : ApprovalGate,
  tools : Map[String, RegisteredTool],
  user_input : String,
  config : LoopConfig,
  memory~ : Array[Message] = [],
  audit~ : @audit.AuditLog? = None,
  logger~ : @log.Logger? = None,
  strategy~ : &CompressionStrategy? = None,
) -> Reply raise AgentLoopError {
  let _ = Session::append(db, session.id(), Message::new(User, user_input)) catch {
    _ => raise loop_error("写入用户消息失败")
  }
  let persona_messages : Array[Message] = []
  for file in ["AGENTS.md", "SOUL.md", "USER.md"] {
    let text = agent.persona_text(file) catch { _ => "" }
    if text != "" {
      persona_messages.push(Message::new(System, text))
    }
  }
  let history_pairs = Session::tail_with_seq(db, session.id(), limit=200) catch {
    _ => raise loop_error("读取历史失败")
  }
  ignore(
    maybe_compact(
      db, gateway, key_lookup, session, config, history_pairs, logger, strategy,
    ),
  )
  let history = Compression::context_history(db, session.id(), history_pairs) catch {
    _ => raw_messages(history_pairs)
  }
  let context = assemble(
    ContextInput::new(
      persona=persona_messages,
      mode_prompt=mode.prompt(),
      memory~,
      history~,
      budget_tokens=config.budget_tokens,
    ),
  )
  log_loop(
    logger,
    @log.Info,
    "context_assembled",
    "组装上下文",
    Json::object({
      "agent_id": Json::string(agent.id()),
      "session_id": Json::string(session.id()),
      "history_messages": Json::number(history.length().to_double()),
      "memory_messages": Json::number(memory.length().to_double()),
      "context_messages": Json::number(context.messages.length().to_double()),
      "context_tokens": Json::number(context.tokens.to_double()),
      "dropped": Json::number(context.dropped.to_double()),
    }),
  )
  let openai_messages : Array[Json] = []
  for message in context.messages {
    openai_messages.push(to_openai_message(message))
  }
  let mut turns = 0
  let mut tool_call_count = 0
  let mut total_input = 0
  let mut total_output = 0
  while turns < config.max_turns {
    let mut request = @llm-gateway.ChatRequest::new(config.model_alias).with_messages(
      openai_messages.copy(),
    )
    match config.temperature {
      Some(value) => request = request.with_temperature(value)
      None => ()
    }
    let started_ms = @env.now()
    let (result, used_provider, used_model) = if config.provider_name != "" {
      let provider = @llm-gateway.find_provider(gateway, config.provider_name) catch {
        _ => raise loop_error("模型调用失败")
      }
      let result = @llm-gateway.chat_once(
        provider.base_url,
        key_lookup(provider.key_ref),
        request,
        config.model_name,
        timeout_ms=gateway.governance.timeout_ms,
        protocol=provider.protocol,
      ) catch {
        error => {
          record_llm_call(
            db,
            agent,
            config.provider_name,
            config.model_name,
            0,
            0,
            started_ms,
            "error",
            @llm-gateway.LlmError::error_code(error),
          )
          log_loop(
            logger,
            @log.Error,
            "model_call_failed",
            "模型调用失败",
            Json::object({
              "agent_id": Json::string(agent.id()),
              "session_id": Json::string(session.id()),
              "provider": Json::string(config.provider_name),
              "model": Json::string(config.model_name),
              "error_code": Json::string(
                @llm-gateway.LlmError::error_code(error),
              ),
              "duration_ms": Json::number(elapsed_ms(started_ms).to_double()),
            }),
          )
          raise loop_error("模型调用失败")
        }
      }
      (result, config.provider_name, config.model_name)
    } else {
      @llm-gateway.chat_with_route_ex(
        gateway,
        key_lookup,
        config.model_alias,
        request,
      ) catch {
        @llm-gateway.RouteFailure::RouteFailure(error~, provider~, model~) => {
          record_llm_call(
            db,
            agent,
            provider,
            model,
            0,
            0,
            started_ms,
            "error",
            @llm-gateway.LlmError::error_code(error),
          )
          log_loop(
            logger,
            @log.Error,
            "model_call_failed",
            "模型调用失败",
            Json::object({
              "agent_id": Json::string(agent.id()),
              "session_id": Json::string(session.id()),
              "provider": Json::string(provider),
              "model": Json::string(model),
              "error_code": Json::string(
                @llm-gateway.LlmError::error_code(error),
              ),
              "duration_ms": Json::number(elapsed_ms(started_ms).to_double()),
            }),
          )
          raise loop_error("模型调用失败")
        }
      }
    }
    record_llm_call(
      db,
      agent,
      used_provider,
      used_model,
      result.input_tokens,
      result.output_tokens,
      started_ms,
      "ok",
      "",
    )
    log_loop(
      logger,
      @log.Info,
      "model_called",
      "模型调用完成",
      Json::object({
        "agent_id": Json::string(agent.id()),
        "session_id": Json::string(session.id()),
        "provider": Json::string(used_provider),
        "model": Json::string(used_model),
        "input_tokens": Json::number(result.input_tokens.to_double()),
        "output_tokens": Json::number(result.output_tokens.to_double()),
        "duration_ms": Json::number(elapsed_ms(started_ms).to_double()),
      }),
    )
    total_input = total_input + result.input_tokens
    total_output = total_output + result.output_tokens
    let assistant = Message::new(Assistant, result.content).with_tool_calls(
      result.tool_calls,
    )
    // E8：一轮里的 assistant + 工具结果攒齐后一次性落库（单事务），
    // 中途失败不会留下半截对话历史。
    let pending : Array[Message] = [assistant]
    if result.tool_calls.length() == 0 {
      ignore(Session::append_batch(db, session.id(), pending) catch { _ => [] })
      return {
        content: result.content,
        tool_calls: tool_call_count,
        input_tokens: total_input,
        output_tokens: total_output,
        turns,
      }
    }
    openai_messages.push(to_openai_message(assistant))
    for call in result.tool_calls {
      let (call_id, name, arguments) = parse_tool_call(call) catch {
        _ => {
          tool_call_count = tool_call_count + 1
          let error_message = Message::new(
            Tool,
            "{\"error\":\"工具调用格式错误\"}",
          )
          pending.push(error_message)
          openai_messages.push(to_openai_message(error_message))
          continue
        }
      }
      let invocation = match tools.get(name) {
        Some(value) => invoke_tool(gate, value, arguments)
        None =>
          {
            risk: Read,
            decision: "unknown",
            ok: false,
            error: "unknown_tool",
            output: Json::object({
              "error": Json::string("未知工具：" + name),
            }),
            duration_ms: 0,
          }
      }
      let (output, truncated) = if config.tool_result_max_tokens > 0 {
        truncate_tool_result(
          invocation.output,
          max_tokens=config.tool_result_max_tokens,
        )
      } else {
        (invocation.output, false)
      }
      audit_tool_call(
        audit, agent, session, name, arguments, invocation, truncated,
      )
      log_loop(
        logger,
        @log.Info,
        "tool_call",
        "工具调用",
        Json::object({
          "agent_id": Json::string(agent.id()),
          "session_id": Json::string(session.id()),
          "tool": Json::string(name),
          "risk": Json::string(invocation.risk.to_string()),
          "decision": Json::string(invocation.decision),
          "ok": Json::boolean(invocation.ok),
          "truncated": Json::boolean(truncated),
          "duration_ms": Json::number(invocation.duration_ms.to_double()),
        }),
      )
      tool_call_count = tool_call_count + 1
      let tool_message = Message::new(Tool, output.stringify())
      pending.push(tool_message)
      let tool_json = Json::object({
        "role": Json::string("tool"),
        "tool_call_id": Json::string(call_id),
        "content": Json::string(output.stringify()),
      })
      openai_messages.push(tool_json)
    }
    ignore(Session::append_batch(db, session.id(), pending) catch { _ => [] })
    turns = turns + 1
  }
  raise loop_error("超过最大轮数：\{config.max_turns}")
}

///|
/// 把注册工具转成 OpenAI `tools` 数组。
fn tools_to_json(tools : Map[String, RegisteredTool]) -> Array[Json] {
  let out : Array[Json] = []
  for _name, tool in tools {
    let parameters = @json.parse(tool.parameters) catch {
      _ => Json::object(Map([]))
    }
    out.push(
      Json::object({
        "type": Json::string("function"),
        "function": Json::object({
          "name": Json::string(tool.name),
          "description": Json::string(tool.description),
          "parameters": parameters,
        }),
      }),
    )
  }
  out
}

///|
/// 流式运行：逐块回调，返回聚合后的最终回复。
///
/// - 每收到一个 SSE 分片就调 `on_chunk`（用于实时推给前端）；
/// - **支持工具调用**：上游把工具调用按片下发时，这里用
///   `merge_tool_call_deltas` 合并，再过审批门执行，把结果作为 tool 消息
///   继续下一轮流式；`on_tool` 用于让前端提示「正在调用某工具」。
///
/// 取消：调用方通过 task group 取消；`chat_with_route_stream_cb` 内部会响应取消。
pub async fn run_stream(
  db : @storage.Db,
  gateway : @llm-gateway.GatewayConfig,
  key_lookup : (String) -> String,
  agent : Agent,
  session : Session,
  mode : Mode,
  gate : ApprovalGate,
  tools : Map[String, RegisteredTool],
  user_input : String,
  on_chunk : (String) -> Unit,
  config : LoopConfig,
  on_think~ : (String) -> Unit = fn(_) {  },
  on_tool~ : (String) -> Unit = fn(_) {  },
  memory~ : Array[Message] = [],
  audit~ : @audit.AuditLog? = None,
  logger~ : @log.Logger? = None,
  strategy~ : &CompressionStrategy? = None,
) -> Reply raise AgentLoopError {
  let _ = Session::append(db, session.id(), Message::new(User, user_input)) catch {
    _ => raise loop_error("写入用户消息失败")
  }
  let persona_messages : Array[Message] = []
  for file in ["AGENTS.md", "SOUL.md", "USER.md"] {
    let text = agent.persona_text(file) catch { _ => "" }
    if text != "" {
      persona_messages.push(Message::new(System, text))
    }
  }
  let history_pairs = Session::tail_with_seq(db, session.id(), limit=200) catch {
    _ => raise loop_error("读取历史失败")
  }
  ignore(
    maybe_compact(
      db, gateway, key_lookup, session, config, history_pairs, logger, strategy,
    ),
  )
  let history = Compression::context_history(db, session.id(), history_pairs) catch {
    _ => raw_messages(history_pairs)
  }
  let context = assemble(
    ContextInput::new(
      persona=persona_messages,
      mode_prompt=mode.prompt(),
      memory~,
      history~,
      budget_tokens=config.budget_tokens,
    ),
  )
  log_loop(
    logger,
    @log.Info,
    "context_assembled",
    "组装上下文",
    Json::object({
      "agent_id": Json::string(agent.id()),
      "session_id": Json::string(session.id()),
      "history_messages": Json::number(history.length().to_double()),
      "memory_messages": Json::number(memory.length().to_double()),
      "context_messages": Json::number(context.messages.length().to_double()),
      "context_tokens": Json::number(context.tokens.to_double()),
      "dropped": Json::number(context.dropped.to_double()),
    }),
  )
  let openai_messages : Array[Json] = []
  for message in context.messages {
    openai_messages.push(to_openai_message(message))
  }
  let tool_specs = tools_to_json(tools)
  let mut turns = 0
  let mut tool_call_count = 0
  let mut total_input = 0
  let mut total_output = 0
  let mut final_content = ""
  while turns < config.max_turns {
    let mut request = @llm-gateway.ChatRequest::new(config.model_alias)
      .with_messages(openai_messages.copy())
      .with_stream(true)
    match config.temperature {
      Some(value) => request = request.with_temperature(value)
      None => ()
    }
    if tool_specs.length() > 0 {
      request = request.with_tools(tool_specs)
    }
    // 真·流式：边读上游边回调，同时累积全文与工具调用分片。
    let content_buf = StringBuilder()
    let think_buf = StringBuilder()
    let chunk_cb = fn(delta) {
      content_buf.write_string(delta)
      on_chunk(delta)
    }
    let think_cb = fn(delta) {
      think_buf.write_string(delta)
      on_think(delta)
    }
    let started_ms = @env.now()
    let calls = if config.provider_name != "" {
      @llm-gateway.chat_stream_provider_cb(
        gateway,
        key_lookup,
        config.provider_name,
        config.model_name,
        request,
        chunk_cb,
        on_think=think_cb,
      ) catch {
        error => {
          record_llm_call(
            db,
            agent,
            config.provider_name,
            config.model_name,
            0,
            0,
            started_ms,
            "error",
            @llm-gateway.LlmError::error_code(error),
          )
          log_loop(
            logger,
            @log.Error,
            "model_call_failed",
            "模型调用失败",
            Json::object({
              "agent_id": Json::string(agent.id()),
              "session_id": Json::string(session.id()),
              "provider": Json::string(config.provider_name),
              "model": Json::string(config.model_name),
              "error_code": Json::string(
                @llm-gateway.LlmError::error_code(error),
              ),
              "duration_ms": Json::number(elapsed_ms(started_ms).to_double()),
            }),
          )
          raise loop_error("流式调用失败")
        }
      }
    } else {
      let (provider_name, model_name) = first_route_target(
        gateway,
        config.model_alias,
      )
      @llm-gateway.chat_with_route_stream_cb(
        gateway,
        key_lookup,
        config.model_alias,
        request,
        chunk_cb,
        on_think=think_cb,
      ) catch {
        error => {
          record_llm_call(
            db,
            agent,
            provider_name,
            model_name,
            0,
            0,
            started_ms,
            "error",
            @llm-gateway.LlmError::error_code(error),
          )
          log_loop(
            logger,
            @log.Error,
            "model_call_failed",
            "模型调用失败",
            Json::object({
              "agent_id": Json::string(agent.id()),
              "session_id": Json::string(session.id()),
              "provider": Json::string(provider_name),
              "model": Json::string(model_name),
              "error_code": Json::string(
                @llm-gateway.LlmError::error_code(error),
              ),
              "duration_ms": Json::number(elapsed_ms(started_ms).to_double()),
            }),
          )
          raise loop_error("流式调用失败")
        }
      }
    }
    let content = content_buf.to_string()
    let thinking = think_buf.to_string()
    final_content = final_content + content
    let prompt_tokens = estimate_request_tokens(openai_messages, tool_specs)
    let output_tokens = @llm-gateway.estimate_tokens(content)
    total_input = total_input + prompt_tokens
    total_output = total_output + output_tokens
    let (used_provider, used_model) = if config.provider_name != "" {
      (config.provider_name, config.model_name)
    } else {
      first_route_target(gateway, config.model_alias)
    }
    // 流式路径拿不到上游 usage：用估算值记账，至少让用量可观测。
    record_llm_call(
      db, agent, used_provider, used_model, prompt_tokens, output_tokens, started_ms,
      "ok", "",
    )
    log_loop(
      logger,
      @log.Info,
      "model_called",
      "流式模型调用完成",
      Json::object({
        "agent_id": Json::string(agent.id()),
        "session_id": Json::string(session.id()),
        "provider": Json::string(used_provider),
        "model": Json::string(used_model),
        "input_tokens": Json::number(prompt_tokens.to_double()),
        "output_tokens": Json::number(output_tokens.to_double()),
        "duration_ms": Json::number(elapsed_ms(started_ms).to_double()),
      }),
    )
    let assistant = Message::new(Assistant, content).with_tool_calls(calls)
    // E8：一轮消息攒齐后同一事务落库；思维链写在该事务分配的 assistant seq 上。
    let pending : Array[Message] = [assistant]
    if calls.length() == 0 {
      let seqs = Session::append_batch(db, session.id(), pending) catch {
        _ => []
      }
      let seq = match seqs.get(0) {
        Some(value) => value
        None => 0
      }
      if thinking != "" && seq > 0 {
        db.exec(
          "UPDATE messages SET reasoning = '" +
          escape_sql(thinking) +
          "' WHERE session_id = '" +
          escape_sql(session.id()) +
          "' AND seq = " +
          seq.to_string(),
        ) catch {
          _ => ()
        }
      }
      return {
        content: final_content,
        tool_calls: tool_call_count,
        input_tokens: total_input,
        output_tokens: total_output,
        turns,
      }
    }
    openai_messages.push(to_openai_message(assistant))
    for call in calls {
      let (call_id, name, arguments) = parse_tool_call(call) catch {
        _ => {
          tool_call_count = tool_call_count + 1
          let error_message = Message::new(
            Tool,
            "{\"error\":\"工具调用格式错误\"}",
          )
          pending.push(error_message)
          openai_messages.push(to_openai_message(error_message))
          continue
        }
      }
      on_tool(name)
      tool_call_count = tool_call_count + 1
      let invocation = match tools.get(name) {
        Some(value) => invoke_tool(gate, value, arguments)
        None =>
          {
            risk: Read,
            decision: "unknown",
            ok: false,
            error: "unknown_tool",
            output: Json::object({
              "error": Json::string("未知工具：" + name),
            }),
            duration_ms: 0,
          }
      }
      let (output, truncated) = if config.tool_result_max_tokens > 0 {
        truncate_tool_result(
          invocation.output,
          max_tokens=config.tool_result_max_tokens,
        )
      } else {
        (invocation.output, false)
      }
      audit_tool_call(
        audit, agent, session, name, arguments, invocation, truncated,
      )
      log_loop(
        logger,
        @log.Info,
        "tool_call",
        "工具调用",
        Json::object({
          "agent_id": Json::string(agent.id()),
          "session_id": Json::string(session.id()),
          "tool": Json::string(name),
          "risk": Json::string(invocation.risk.to_string()),
          "decision": Json::string(invocation.decision),
          "ok": Json::boolean(invocation.ok),
          "truncated": Json::boolean(truncated),
          "duration_ms": Json::number(invocation.duration_ms.to_double()),
        }),
      )
      let tool_message = Message::new(Tool, output.stringify())
      pending.push(tool_message)
      openai_messages.push(
        Json::object({
          "role": Json::string("tool"),
          "tool_call_id": Json::string(call_id),
          "content": Json::string(output.stringify()),
        }),
      )
    }
    let seqs = Session::append_batch(db, session.id(), pending) catch {
      _ => []
    }
    let seq = match seqs.get(0) {
      Some(value) => value
      None => 0
    }
    if thinking != "" && seq > 0 {
      db.exec(
        "UPDATE messages SET reasoning = '" +
        escape_sql(thinking) +
        "' WHERE session_id = '" +
        escape_sql(session.id()) +
        "' AND seq = " +
        seq.to_string(),
      ) catch {
        _ => ()
      }
    }
    turns = turns + 1
  }
  raise loop_error("超过最大轮数：\{config.max_turns}")
}
