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
/// 工具执行器：输入参数（JSON），返回结果（JSON）。
pub type ToolHandler = (Json) -> Json

///|
/// 一个已注册的工具。
pub struct RegisteredTool {
  name : String
  description : String
  risk : Risk
  handler : ToolHandler
}

///|
pub fn RegisteredTool::new(
  name : String,
  description : String,
  risk : Risk,
  handler : ToolHandler,
) -> RegisteredTool {
  { name, description, risk, handler, }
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
}

///|
pub fn LoopConfig::new(model_alias : String) -> LoopConfig {
  { model_alias, budget_tokens: 8192, max_turns: 8, }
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
/// 跑一次 Agent 循环：组装上下文 → 调模型 → 执行工具 → 落库。
///
/// 流程：
/// 1. 把用户输入落库；
/// 2. 组装上下文（人格 + 模式 + 历史，受预算裁剪）；
/// 3. 循环调模型：有 `tool_calls` 就逐个过审批门、执行、把结果落库；
/// 4. 没有工具调用时返回最终回复。
///
/// 审批门只做「放行 / 待批准 / 拒绝」判定，不执行操作；被拒绝的工具调用作为
/// 一条 `tool` 消息写回，模型能看到拒绝原因。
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
  let history = Session::tail(db, session.id(), limit=200) catch {
    _ => raise loop_error("读取历史失败")
  }
  let context = assemble(
    ContextInput::new(
      persona=persona_messages,
      mode_prompt=mode.prompt(),
      memory=[],
      history~,
      budget_tokens=config.budget_tokens,
    ),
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
    let request = @llm-gateway.ChatRequest::new(config.model_alias).with_messages(
      openai_messages.copy(),
    )
    let result = @llm-gateway.chat_with_route(
      gateway,
      key_lookup,
      config.model_alias,
      request,
    ) catch {
      _ => raise loop_error("模型调用失败")
    }
    total_input = total_input + result.input_tokens
    total_output = total_output + result.output_tokens
    let assistant = Message::new(Assistant, result.content).with_tool_calls(
      result.tool_calls,
    )
    ignore(Session::append(db, session.id(), assistant) catch { _ => 0 })
    if result.tool_calls.length() == 0 {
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
          ignore(
            Session::append(db, session.id(), error_message) catch {
              _ => 0
            },
          )
          openai_messages.push(to_openai_message(error_message))
          continue
        }
      }
      let tool = tools.get(name)
      let (risk, output) = match tool {
        Some(value) => {
          let decision = gate.decide(value.risk, value.name)
          let output = match decision {
            Allow => (value.handler)(arguments)
            NeedsApproval(reason) =>
              Json::object({
                "error": Json::string(reason),
                "needs_approval": Json::boolean(true),
              })
            Deny(reason) =>
              Json::object({
                "error": Json::string(reason),
                "denied": Json::boolean(true),
              })
          }
          (value.risk, output)
        }
        None =>
          (
            Read,
            Json::object({ "error": Json::string("未知工具：" + name) }),
          )
      }
      let _ = risk
      tool_call_count = tool_call_count + 1
      let tool_message = Message::new(Tool, output.stringify())
      ignore(Session::append(db, session.id(), tool_message) catch { _ => 0 })
      let tool_json = Json::object({
        "role": Json::string("tool"),
        "tool_call_id": Json::string(call_id),
        "content": Json::string(output.stringify()),
      })
      openai_messages.push(tool_json)
    }
    turns = turns + 1
  }
  raise loop_error("超过最大轮数：\{config.max_turns}")
}

///|
/// 流式运行：逐块回调，返回聚合后的最终回复。
///
/// 与 `run_once` 的差异：
/// - 每收到一个 SSE 分片就调 `on_chunk`（用于实时推给前端）；
/// - **不支持工具调用**（多轮往返在流式语义下不清晰），
///   上游若返回 `tool_calls` 只计数、不执行。
///
/// 取消：调用方通过 task group 取消；`chat_with_route_stream` 内部会响应取消，
/// 此时不会有半条助手消息落库（消息只在聚合完成后写一次）。
pub async fn run_stream(
  db : @storage.Db,
  gateway : @llm-gateway.GatewayConfig,
  key_lookup : (String) -> String,
  agent : Agent,
  session : Session,
  mode : Mode,
  user_input : String,
  on_chunk : (String) -> Unit,
  config : LoopConfig,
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
  let history = Session::tail(db, session.id(), limit=200) catch {
    _ => raise loop_error("读取历史失败")
  }
  let context = assemble(
    ContextInput::new(
      persona=persona_messages,
      mode_prompt=mode.prompt(),
      memory=[],
      history~,
      budget_tokens=config.budget_tokens,
    ),
  )
  let openai_messages : Array[Json] = []
  for message in context.messages {
    openai_messages.push(to_openai_message(message))
  }
  let request = @llm-gateway.ChatRequest::new(config.model_alias)
    .with_messages(openai_messages)
    .with_stream(true)
  let payloads = @llm-gateway.chat_with_route_stream(
    gateway,
    key_lookup,
    config.model_alias,
    request,
  ) catch {
    _ => raise loop_error("流式调用失败")
  }
  let deltas : Array[@llm-gateway.StreamDelta] = []
  for payload in payloads {
    let chunk = @json.parse(payload) catch { _ => Json::null() }
    let delta = @llm-gateway.delta_of(chunk)
    if delta.content != "" {
      on_chunk(delta.content)
    }
    deltas.push(delta)
  }
  let (content, _tools, _finish) = @llm-gateway.aggregate_deltas(deltas)
  let assistant = Message::new(Assistant, content)
  ignore(Session::append(db, session.id(), assistant) catch { _ => 0 })
  {
    content,
    tool_calls: 0,
    input_tokens: @llm-gateway.estimate_tokens(content),
    output_tokens: 0,
    turns: 0,
  }
}
