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
/// 召回 Agent 级长期记忆，转成注入上下文的 system 消息。
///
/// 记忆表没迁移 / 召回失败都按「没有记忆」处理，不阻断对话。
fn recall_context_memory(
  db : @storage.Db,
  agent_id : String,
  query : String,
) -> Array[@agent-engine.Message] {
  let bucket = @memory.Bucket::get_or_create(
    db,
    agent_id,
    @memory.Scope::Agent,
    agent_id,
  ) catch {
    _ => return []
  }
  let request = @memory.RecallRequest::new(
    bucket,
    @memory.RecallScene::Direct,
    query,
  ).with_limit(5)
  let hits = @memory.recall(db, request) catch { _ => return [] }
  let out : Array[@agent-engine.Message] = []
  for hit in hits {
    let content = hit.item.content()
    if content == "" {
      continue
    }
    out.push(
      @agent-engine.Message::new(
        @agent-engine.Role::System,
        "相关长期记忆：" + content,
      ),
    )
  }
  out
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
/// - `channel` 决定会话归属（`web` / `qq-official` / …）：
///   渠道消息必须用**自己的 channel**，否则会和控制台对话混进同一个会话
/// - 未配置 provider 时抛 `ChatError("no_provider")`，由上层返回 503
pub async fn send_message(
  db : @storage.Db,
  data_dir : String,
  agent_id : String,
  peer_id : String,
  content : String,
  tools~ : Map[String, @agent-engine.RegisteredTool] = Map([]),
  mode_name~ : String = "companion",
  channel~ : String = "web",
  /// 显式指定上游 + 模型；空串时走 `models.default` 别名。
  provider~ : String = "",
  model~ : String = "",
  /// 显式指定会话 id（slash 命令 /new、/resume 切换后的会话）；
  /// 必须同时带 agent_id 校验归属，空串时按四字段打开。
  session~ : String = "",
  /// 采样温度；`None` 表示不传 temperature 参数。
  temperature~ : Double? = None,
  /// 审批门模式（由 /permissions 设置）；渠道消息不授信放行。
  approval~ : @agent-engine.ApprovalMode = @agent-engine.Normal,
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
  let opened = if session != "" {
    // 必须校验归属：不能只按 id 取会话，否则会话 id 泄露等于越权。
    let owned = @agent-engine.Session::find_owned(
      db,
      agent.id(),
      channel,
      peer,
      mode_name,
      session,
    ) catch {
      _ => raise chat_error("session_open_failed")
    }
    match owned {
      Some(value) => value
      None => raise chat_error("session_not_owned")
    }
  } else {
    @agent-engine.Session::open(db, agent.id(), channel, peer, mode_name) catch {
      _ => raise chat_error("session_open_failed")
    }
  }
  let session = opened
  publish_chat_event(
    data_dir,
    session.id(),
    "user",
    Json::object({
      "role": Json::string("user"),
      "content": Json::string(content),
    }),
  )
  let gate = @agent-engine.ApprovalGate::new(approval)
  let mut loop_config = if provider != "" && model != "" {
    @agent-engine.LoopConfig::new("default").with_provider(provider, model)
  } else {
    @agent-engine.LoopConfig::new("default")
  }
  match temperature {
    Some(value) => loop_config = loop_config.with_temperature(value)
    None => ()
  }
  // 真实 key 解析：env > vault > 全局 env。之前这里写死空串，
  // 等于控制台对话永远不带 Authorization，配了上游也必然 401。
  // key_lookup 是同步闭包而 vault 读取是 async，所以先把所有上游的
  // key 解析进一张表，闭包只查表。
  let keys : Map[String, String] = Map([])
  for provider in config.providers {
    let secret = lookup_api_key(data_dir, provider.key_ref) catch { _ => "" }
    keys[provider.key_ref] = secret
  }
  let key_lookup = fn(reference : String) -> String {
    match keys.get(reference) {
      Some(value) => value
      None => ""
    }
  }
  // 记忆注入上下文 + Write/Dangerous 工具调用写审计（与建表/控制台同一批文件）。
  let memory = recall_context_memory(db, agent.id(), content)
  let audit = @audit.AuditLog::new(data_dir + "/audit.jsonl")
  let replied = @agent-engine.run_once(
    db,
    config,
    key_lookup,
    agent,
    session,
    mode,
    gate,
    tools,
    content,
    loop_config,
    memory~,
    audit=Some(audit),
  ) catch {
    @agent-engine.AgentLoopError(message~) => raise chat_error(
      "agent_loop_failed：" + message,
    )
    _ => raise chat_error("agent_loop_failed")
  }
  let reply = replied
  // M2：对话结束后把用户消息与回复交给写回策略（保守规则抽取 + 去重合并），
  // source_ref 带真实 session_id，可溯源；写回失败不阻断对话。
  write_back_turn_best_effort(
    db,
    agent.id(),
    session.id(),
    content,
    reply.content(),
  )
  publish_chat_event(
    data_dir,
    session.id(),
    "assistant",
    Json::object({
      "role": Json::string("assistant"),
      "content": Json::string(reply.content()),
      "input_tokens": Json::number(reply.input_tokens().to_double()),
      "output_tokens": Json::number(reply.output_tokens().to_double()),
      "tool_calls": Json::number(reply.tool_calls().to_double()),
    }),
  )
  {
    session_id: session.id(),
    content: reply.content(),
    input_tokens: reply.input_tokens(),
    output_tokens: reply.output_tokens(),
    tool_calls: reply.tool_calls(),
  }
}

///|
/// 对话结束后的记忆写回（best-effort）：记忆表未迁移或写回失败都不影响回答。
fn write_back_turn_best_effort(
  db : @storage.Db,
  agent_id : String,
  session_id : String,
  user_text : String,
  assistant_text : String,
) -> Unit {
  let bucket = @memory.Bucket::get_or_create(
    db,
    agent_id,
    @memory.Scope::Agent,
    agent_id,
  ) catch {
    _ => return
  }
  let _ = @memory.write_back_turn(
    db,
    bucket,
    "conversation",
    @memory.Visibility::Private,
    user_text,
    assistant_text=assistant_text,
    session_id=session_id,
    retries=1,
  )
}

///|
/// 发送结果（把错误收敛成值，便于 HTTP 层分支）。
pub(all) enum SendResult {
  Sent(ChatOutcome)
  Failed(String)
}

///|
/// 流式发送：与 send_message 相同的会话 / key 解析，但走 run_stream，
/// 每收到一个内容增量调 `on_chunk`（同步回调，供 SSE 队列推送）。
pub async fn stream_message(
  db : @storage.Db,
  data_dir : String,
  agent_id : String,
  peer_id : String,
  content : String,
  on_chunk : (String) -> Unit,
  on_think : (String) -> Unit,
  on_tool~ : (String) -> Unit = fn(_) {  },
  tools~ : Map[String, @agent-engine.RegisteredTool] = Map([]),
  mode_name~ : String = "companion",
  session_id~ : String = "",
  new_session~ : Bool = false,
  provider~ : String = "",
  model~ : String = "",
  /// 用户在本轮显式授权危险工具（shell / 出网）：跳过审批门的风险拦截。
  trust_tools~ : Bool = false,
  /// 会话归属渠道（`web` / `qq-official` / …）。
  channel~ : String = "web",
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
  let session = if session_id != "" {
    let existing = @agent-engine.Session::find_by_id(db, session_id) catch {
      _ => None
    }
    match existing {
      Some(value) => value
      None => raise chat_error("session_not_found")
    }
  } else if new_session {
    @agent-engine.Session::create_new(db, agent.id(), channel, peer, mode_name) catch {
      _ => raise chat_error("session_open_failed")
    }
  } else {
    @agent-engine.Session::open(db, agent.id(), channel, peer, mode_name) catch {
      _ => raise chat_error("session_open_failed")
    }
  }
  let sid = session.id()
  publish_chat_event(
    data_dir,
    sid,
    "user",
    Json::object({
      "role": Json::string("user"),
      "content": Json::string(content),
    }),
  )
  let keys : Map[String, String] = Map([])
  for provider in config.providers {
    let secret = lookup_api_key(data_dir, provider.key_ref) catch { _ => "" }
    keys[provider.key_ref] = secret
  }
  let key_lookup = fn(reference : String) -> String {
    match keys.get(reference) {
      Some(value) => value
      None => ""
    }
  }
  let loop_config = if provider != "" && model != "" {
    @agent-engine.LoopConfig::new("default").with_provider(provider, model)
  } else {
    @agent-engine.LoopConfig::new("default")
  }
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
  let on_chunk_publish = fn(chunk : String) {
    publish_chat_event(
      data_dir,
      sid,
      "delta",
      Json::object({ "text": Json::string(chunk) }),
    )
    on_chunk(chunk)
  }
  let on_think_publish = fn(think : String) {
    publish_chat_event(
      data_dir,
      sid,
      "think",
      Json::object({ "text": Json::string(think) }),
    )
    on_think(think)
  }
  let on_tool_publish = fn(name : String) {
    publish_chat_event(
      data_dir,
      sid,
      "tool",
      Json::object({ "name": Json::string(name) }),
    )
    on_tool(name)
  }
  let memory = recall_context_memory(db, agent.id(), content)
  let audit = @audit.AuditLog::new(data_dir + "/audit.jsonl")
  let reply = @agent-engine.run_stream(
    db,
    config,
    key_lookup,
    agent,
    session,
    mode,
    if trust_tools {
      gate.trust_all()
    } else {
      gate
    },
    tools,
    content,
    on_chunk_publish,
    loop_config,
    on_think=on_think_publish,
    on_tool=on_tool_publish,
    memory~,
    audit=Some(audit),
  ) catch {
    @agent-engine.AgentLoopError(message~) => raise chat_error(
      "agent_loop_failed：" + message,
    )
    _ => raise chat_error("agent_loop_failed")
  }
  publish_chat_event(
    data_dir,
    sid,
    "done",
    Json::object({
      "role": Json::string("assistant"),
      "content": Json::string(reply.content()),
      "input_tokens": Json::number(reply.input_tokens().to_double()),
      "output_tokens": Json::number(reply.output_tokens().to_double()),
      "tool_calls": Json::number(reply.tool_calls().to_double()),
    }),
  )
  {
    session_id: sid,
    content: reply.content(),
    input_tokens: reply.input_tokens(),
    output_tokens: reply.output_tokens(),
    tool_calls: reply.tool_calls(),
  }
}
