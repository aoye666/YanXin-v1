///|
/// llm-gateway 的进程内服务入口：供 core / 插件 / IPC 调用。
///
/// 与 HTTP 层共用同一套路由、治理（重试/限流/超时）、usage 记账与脱敏日志；
/// 服务本身不打印 prompt / key，日志走 `foundation/log`。

///|
/// 服务实例：配置 + key 解析 + 可选统计库 + 并发限流 + 可选日志器。
pub struct LlmService {
  config : GatewayConfig
  key_lookup : (String) -> String
  db : @storage.Db?
  limiter : Limiter
  logger : @log.Logger?
}

///|
pub fn LlmService::new(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  db~ : @storage.Db? = None,
  logger~ : @log.Logger? = None,
) -> LlmService {
  {
    config,
    key_lookup,
    db,
    limiter: Limiter::new(config.governance.max_concurrency),
    logger,
  }
}

///|
pub fn LlmService::config(self : LlmService) -> GatewayConfig {
  self.config
}

///|
/// 构造一条只含元数据的日志（不含 prompt / key / 响应正文）。
fn llm_log_metadata(
  agent_id : String,
  task_id : String,
  provider : String,
  model : String,
  duration_ms : Int32,
  input_tokens : Int32,
  output_tokens : Int32,
  status : String,
  error_code : String,
) -> Json {
  Json::object({
    "agent_id": Json::string(agent_id),
    "task_id": Json::string(task_id),
    "provider": Json::string(provider),
    "model": Json::string(model),
    "duration_ms": Json::number(duration_ms.to_double()),
    "input_tokens": Json::number(input_tokens.to_double()),
    "output_tokens": Json::number(output_tokens.to_double()),
    "status": Json::string(status),
    "error_code": Json::string(error_code),
  })
}

///|
async fn LlmService::log(
  self : LlmService,
  level : @log.LogLevel,
  event : String,
  message : String,
  metadata : Json,
) -> Unit noraise {
  match self.logger {
    Some(logger) => {
      logger.log(
        level,
        "llm-gateway",
        message,
        category="llm",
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
fn llm_elapsed_ms(started_ms : UInt64) -> Int32 {
  let finished = @env.now()
  if finished > started_ms {
    (finished - started_ms).to_int()
  } else {
    0
  }
}

///|
/// 进程内非流式 chat：带并发限流、路由重试、usage 记账与脱敏日志。
pub async fn LlmService::chat(
  self : LlmService,
  model : String,
  request : ChatRequest,
  agent_id~ : String = "",
  task_id~ : String = "",
) -> ChatResult raise LlmError {
  self.limiter.acquire()
  defer self.limiter.release()
  let started_ms = @env.now()
  let outcome = chat_with_route_ex(
    self.config,
    self.key_lookup,
    model,
    request,
  ) catch {
    RouteFailure(error~, provider~, model~) => {
      let duration_ms = llm_elapsed_ms(started_ms)
      record_usage_call(
        self.db,
        started_ms,
        agent_id,
        task_id,
        provider,
        model,
        0,
        0,
        "error",
        LlmError::error_code(error),
      )
      self.log(
        @log.Warn,
        "llm.chat.error",
        "llm chat failed",
        llm_log_metadata(
          agent_id,
          task_id,
          provider,
          model,
          duration_ms,
          0,
          0,
          "error",
          LlmError::error_code(error),
        ),
      )
      raise error
    }
  }
  let (result, provider, upstream_model) = outcome
  let duration_ms = llm_elapsed_ms(started_ms)
  record_usage_call(
    self.db,
    started_ms,
    agent_id,
    task_id,
    provider,
    upstream_model,
    result.input_tokens,
    result.output_tokens,
    "ok",
    "",
  )
  self.log(
    @log.Info,
    "llm.chat",
    "llm chat",
    llm_log_metadata(
      agent_id,
      task_id,
      provider,
      upstream_model,
      duration_ms,
      result.input_tokens,
      result.output_tokens,
      "ok",
      "",
    ),
  )
  result
}

///|
/// 进程内 embeddings：带并发限流、路由重试、usage 记账与脱敏日志。
pub async fn LlmService::embed(
  self : LlmService,
  model : String,
  input : Json,
  agent_id~ : String = "",
  task_id~ : String = "",
) -> Json raise LlmError {
  self.limiter.acquire()
  defer self.limiter.release()
  let started_ms = @env.now()
  let outcome = embeddings_with_route_ex(
    self.config,
    self.key_lookup,
    model,
    input,
  ) catch {
    RouteFailure(error~, provider~, model~) => {
      let duration_ms = llm_elapsed_ms(started_ms)
      record_usage_call(
        self.db,
        started_ms,
        agent_id,
        task_id,
        provider,
        model,
        0,
        0,
        "error",
        LlmError::error_code(error),
      )
      self.log(
        @log.Warn,
        "llm.embed.error",
        "llm embeddings failed",
        llm_log_metadata(
          agent_id,
          task_id,
          provider,
          model,
          duration_ms,
          0,
          0,
          "error",
          LlmError::error_code(error),
        ),
      )
      raise error
    }
  }
  let (payload, provider, upstream_model) = outcome
  let duration_ms = llm_elapsed_ms(started_ms)
  let input_tokens = embedding_tokens(payload)
  record_usage_call(
    self.db,
    started_ms,
    agent_id,
    task_id,
    provider,
    upstream_model,
    input_tokens,
    0,
    "ok",
    "",
  )
  self.log(
    @log.Info,
    "llm.embed",
    "llm embeddings",
    llm_log_metadata(
      agent_id,
      task_id,
      provider,
      upstream_model,
      duration_ms,
      input_tokens,
      0,
      "ok",
      "",
    ),
  )
  payload
}

///|
/// 进程内 model 列表（与 HTTP `/v1/models` 同形状）。
pub fn LlmService::models(self : LlmService) -> Json {
  models_payload(self.config)
}

///|
/// HTTP 入口装配：复用同一份配置 / key 解析 / 统计库 / 并发限流。
pub async fn LlmService::handle_http(
  self : LlmService,
  request : @http.Request,
  conn : @http.ServerConnection,
) -> Unit {
  let limiter = self.limiter
  handle_request(
    self.config,
    self.key_lookup,
    self.db,
    request,
    conn,
    limiter~,
  )
}

///|
fn ipc_error_json(code : String, message : String) -> Json {
  Json::object({
    "ok": Json::boolean(false),
    "error_code": Json::string(code),
    "message": Json::string(message),
  })
}

///|
/// IPC 方法分派（同步语义，返回 JSON；错误收敛成 `{"ok":false,...}`）。
///
/// 方法：
/// - `llm/chat`（别名 `chat`）：params `{model, messages[], tools?[], agent_id?, task_id?}`
/// - `llm/embed`（别名 `embeddings`）：params `{model, input, agent_id?, task_id?}`
/// - `llm/models`（别名 `models`）：返回 OpenAI 兼容模型列表
pub async fn LlmService::handle_ipc(
  self : LlmService,
  method_name : String,
  params : Json,
) -> Json noraise {
  match method_name {
    "llm/models" | "models" => self.models()
    "llm/chat" | "chat" => {
      let fields = json_map(params)
      let model = map_text(fields, "model")
      let messages = map_array(fields, "messages")
      let tools = map_array(fields, "tools")
      if model == "" || messages.length() == 0 {
        return ipc_error_json("BAD_REQUEST", "llm/chat 需要 model 与 messages")
      }
      let agent_id = map_text(fields, "agent_id")
      let task_id = map_text(fields, "task_id")
      let request = ChatRequest::new(model)
        .with_messages(messages)
        .with_tools(tools)
      let result = self.chat(
        model,
        request,
        agent_id~,
        task_id~,
      ) catch {
        error => return ipc_error_json(
          LlmError::error_code(error),
          LlmError::message(error),
        )
      }
      Json::object({
        "ok": Json::boolean(true),
        "content": Json::string(result.content),
        "tool_calls": Json::array(result.tool_calls),
        "finish_reason": Json::string(result.finish_reason),
        "input_tokens": Json::number(result.input_tokens.to_double()),
        "output_tokens": Json::number(result.output_tokens.to_double()),
        "estimated_tokens": Json::boolean(result.estimated_tokens),
      })
    }
    "llm/embed" | "embeddings" => {
      let fields = json_map(params)
      let model = map_text(fields, "model")
      let input = match fields.get("input") {
        Some(value) => value
        None => return ipc_error_json("BAD_REQUEST", "llm/embed 需要 model 与 input")
      }
      if model == "" {
        return ipc_error_json("BAD_REQUEST", "llm/embed 需要 model 与 input")
      }
      let agent_id = map_text(fields, "agent_id")
      let task_id = map_text(fields, "task_id")
      let payload = self.embed(
        model,
        input,
        agent_id~,
        task_id~,
      ) catch {
        error => return ipc_error_json(
          LlmError::error_code(error),
          LlmError::message(error),
        )
      }
      Json::object({ "ok": Json::boolean(true), "data": payload })
    }
    _ =>
      ipc_error_json(
        "UNKNOWN_METHOD",
        "未知 llm IPC 方法：\{method_name}（可用 llm/chat、llm/embed、llm/models）",
      )
  }
}

///|
/// 在 `socket_path` 起 IPC 服务并持续处理（阻塞到连接/程序结束）。
/// 收到 `cancel` 由 `IpcServer` 取消在途请求（见 foundation/ipc）。
pub async fn LlmService::serve_ipc(
  self : LlmService,
  socket_path : String,
  queue_limit~ : Int32 = @ipc.MAX_QUEUE_LENGTH,
) -> Unit raise @ipc.IpcError {
  let server = @ipc.IpcServer::start(socket_path, queue_limit~)
  defer server.close()
  server.serve_forever_async(async fn(method_name, params) noraise {
    self.handle_ipc(method_name, params)
  })
}

///|
/// 由同步 key 查找表（例如已从 vault 读出的 Map）校验并整理 provider 密钥表。
/// 任一 provider 的 key_ref 缺失或为空就显式抛 `LlmError::Auth`，
/// 不再静默回退环境变量 / 空串（spec Success Criteria 9）。
pub fn provider_keys_from_lookup(
  config : GatewayConfig,
  lookup : (String) -> String?,
) -> Map[String, String] raise LlmError {
  let keys : Map[String, String] = Map([])
  for provider in config.providers {
    match lookup(provider.key_ref) {
      Some(value) if value != "" => keys[provider.key_ref] = value
      _ => raise missing_key_error(provider.key_ref)
    }
  }
  keys
}

///|
/// 把 provider 密钥表包成 key_lookup 闭包（缺失返回空串，路由层会报 AUTH）。
pub fn key_lookup_from_map(
  keys : Map[String, String],
) -> (String) -> String {
  fn(reference : String) -> String {
    match keys.get(reference) {
      Some(value) => value
      None => ""
    }
  }
}
