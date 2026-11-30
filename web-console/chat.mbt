///|
/// 对话发送错误。
pub(all) suberror ChatError {
  ChatError(message~ : String)
}

///|
fn chat_error(message : String) -> ChatError {
  ChatError::ChatError(message~)
}

///|
/// 读取数据目录里的网关配置；没有配置或解析失败时返回 `None`。
pub async fn load_gateway(data_dir : String) -> @llm-gateway.GatewayConfig? {
  let path = data_dir + "/config.yml"
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return None
  }
  let raw = @config.load_yaml_file(path) catch { _ => return None }
  let parsed = @llm-gateway.parse_gateway_config(raw) catch { _ => return None }
  Some(parsed)
}

///|
/// 一次对话发送的结果。
pub struct ChatOutcome {
  session_id : String
  content : String
  input_tokens : Int32
  output_tokens : Int32
  tool_calls : Int32
}

///|
pub fn ChatOutcome::to_json(self : ChatOutcome) -> Json {
  Json::object({
    "session_id": Json::string(self.session_id),
    "content": Json::string(self.content),
    "input_tokens": Json::number(self.input_tokens.to_double()),
    "output_tokens": Json::number(self.output_tokens.to_double()),
    "tool_calls": Json::number(self.tool_calls.to_double()),
  })
}

///|
/// 发送一条消息并跑一次 Agent 循环。
///
/// - `peer_id` 为空时用 `web`（控制台内的会话按 peer 隔离）
/// - 未配置 provider 时抛 `ChatError("no_provider")`，由上层返回 503
pub async fn send_message(
  db : @storage.Db,
  data_dir : String,
  agent_id : String,
  peer_id : String,
  content : String,
  mode_name~ : String = "companion",
) -> ChatOutcome raise ChatError {
  guard agent_id != "" else { raise chat_error("缺少 agent_id") }
  guard content != "" else { raise chat_error("消息不能为空") }
  let loaded = load_gateway(data_dir) catch { _ => None }
  let config = match loaded {
    Some(value) => value
    None => raise chat_error("no_provider")
  }
  let found = @agent-engine.Agent::find(db, agent_id) catch {
    _ => raise chat_error("agent_lookup_failed")
  }
  let agent = match found {
    Some(value) => value
    None => raise chat_error("agent_not_found")
  }
  let companion = @agent-engine.builtin_mode("companion") catch {
    _ => raise chat_error("mode_not_found")
  }
  let mode = @agent-engine.builtin_mode(mode_name) catch { _ => companion }
  let peer = if peer_id == "" { "web" } else { peer_id }
  let opened = @agent-engine.Session::open(
    db,
    agent.id(),
    "web",
    peer,
    mode_name,
  ) catch {
    _ => raise chat_error("session_open_failed")
  }
  let session = opened
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
  let tools : Map[String, @agent-engine.RegisteredTool] = Map([])
  let loop_config = @agent-engine.LoopConfig::new("default")
  let replied = @agent-engine.run_once(
    db,
    config,
    fn(_ref) { "" },
    agent,
    session,
    mode,
    gate,
    tools,
    content,
    loop_config,
  ) catch {
    _ => raise chat_error("agent_loop_failed")
  }
  let reply = replied
  {
    session_id: session.id(),
    content: reply.content(),
    input_tokens: reply.input_tokens(),
    output_tokens: reply.output_tokens(),
    tool_calls: reply.tool_calls(),
  }
}

///|
/// 发送结果（把错误收敛成值，便于 HTTP 层分支）。
pub(all) enum SendResult {
  Sent(ChatOutcome)
  Failed(String)
}
