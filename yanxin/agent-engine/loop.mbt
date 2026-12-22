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
}

///|
pub fn LoopConfig::new(model_alias : String) -> LoopConfig {
  {
    model_alias,
    budget_tokens: 8192,
    max_turns: 8,
    provider_name: "",
    model_name: "",
  }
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
    let result = if config.provider_name != "" {
      let provider = @llm-gateway.find_provider(gateway, config.provider_name) catch {
        _ => raise loop_error("模型调用失败")
      }
      @llm-gateway.chat_once(
        provider.base_url,
        key_lookup(provider.key_ref),
        request,
        config.model_name,
        timeout_ms=gateway.governance.timeout_ms,
        protocol=provider.protocol,
      ) catch {
        _ => raise loop_error("模型调用失败")
      }
    } else {
      @llm-gateway.chat_with_route(
        gateway,
        key_lookup,
        config.model_alias,
        request,
      ) catch {
        _ => raise loop_error("模型调用失败")
      }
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
            Allow =>
              (value.handler)(arguments) catch {
                _ =>
                  Json::object({
                    "error": Json::string("工具执行失败：" + value.name),
                  })
              }
            NeedsApproval(reason) =>
              Json::object({
                "error": Json::string(
                  "审批门拦截：该操作需要用户确认（" +
                  reason +
                  "），本轮未执行",
                ),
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
  let tool_specs = tools_to_json(tools)
  let mut turns = 0
  let mut tool_call_count = 0
  let mut total_input = 0
  let total_output = 0
  let mut final_content = ""
  while turns < config.max_turns {
    let mut request = @llm-gateway.ChatRequest::new(config.model_alias)
      .with_messages(openai_messages.copy())
      .with_stream(true)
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
        _ => raise loop_error("流式调用失败")
      }
    } else {
      @llm-gateway.chat_with_route_stream_cb(
        gateway,
        key_lookup,
        config.model_alias,
        request,
        chunk_cb,
        on_think=think_cb,
      ) catch {
        _ => raise loop_error("流式调用失败")
      }
    }
    let content = content_buf.to_string()
    let thinking = think_buf.to_string()
    final_content = final_content + content
    total_input = total_input + @llm-gateway.estimate_tokens(content)
    let assistant = Message::new(Assistant, content).with_tool_calls(calls)
    let seq = Session::append(db, session.id(), assistant) catch { _ => 0 }
    // 思维链落库（旧库无 reasoning 列时静默跳过）。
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
    if calls.length() == 0 {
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
          ignore(
            Session::append(db, session.id(), error_message) catch {
              _ => 0
            },
          )
          openai_messages.push(to_openai_message(error_message))
          continue
        }
      }
      on_tool(name)
      tool_call_count = tool_call_count + 1
      let output = match tools.get(name) {
        Some(value) =>
          match gate.decide(value.risk, value.name) {
            Allow =>
              (value.handler)(arguments) catch {
                _ =>
                  Json::object({
                    "error": Json::string("工具执行失败：" + value.name),
                  })
              }
            NeedsApproval(reason) =>
              Json::object({
                "error": Json::string(
                  "审批门拦截：该操作需要用户确认（" +
                  reason +
                  "），本轮未执行",
                ),
                "needs_approval": Json::boolean(true),
              })
            Deny(reason) =>
              Json::object({
                "error": Json::string(reason),
                "denied": Json::boolean(true),
              })
          }
        None =>
          Json::object({ "error": Json::string("未知工具：" + name) })
      }
      let tool_message = Message::new(Tool, output.stringify())
      ignore(Session::append(db, session.id(), tool_message) catch { _ => 0 })
      openai_messages.push(
        Json::object({
          "role": Json::string("tool"),
          "tool_call_id": Json::string(call_id),
          "content": Json::string(output.stringify()),
        }),
      )
    }
    turns = turns + 1
  }
  raise loop_error("超过最大轮数：\{config.max_turns}")
}
