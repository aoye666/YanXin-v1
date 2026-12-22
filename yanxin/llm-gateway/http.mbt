///|
/// HTTP 层的响应构造辅助。
async fn json_response(
  conn : @http.ServerConnection,
  code : Int32,
  reason : String,
  payload : Json,
) -> Unit {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  conn.send_response(code, reason, extra_headers=headers) catch {
    _ => return
  }
  conn.write(@utf8.encode(payload.stringify())) catch {
    _ => ()
  }
  conn.end_response() catch {
    _ => ()
  }
}

///|
async fn error_response(
  conn : @http.ServerConnection,
  code : Int32,
  reason : String,
  message : String,
  error_type~ : String = "invalid_request_error",
) -> Unit {
  json_response(
    conn,
    code,
    reason,
    Json::object({
      "error": Json::object({
        "message": Json::string(message),
        "type": Json::string(error_type),
      }),
    }),
  )
}

///|
/// 模型列表响应：别名 + 每个 provider 的模型。
pub fn models_payload(config : GatewayConfig) -> Json {
  let data : Array[Json] = []
  for entry in config.aliases {
    data.push(
      Json::object({
        "id": Json::string(entry.alias_name),
        "object": Json::string("model"),
        "owned_by": Json::string("yanxin"),
      }),
    )
  }
  for provider in config.providers {
    for model in provider.models {
      data.push(
        Json::object({
          "id": Json::string(model),
          "object": Json::string("model"),
          "owned_by": Json::string(provider.name),
        }),
      )
    }
  }
  Json::object({ "object": Json::string("list"), "data": Json::array(data) })
}

///|
/// 从 chat 请求体里取模型名与消息。
pub fn parse_chat_request(
  body : Json,
) -> (String, Array[Json], Array[Json], Bool) raise LlmError {
  let map = match body {
    Object(map) => map
    _ => raise LlmError::BadRequest(message="请求体必须是 JSON 对象")
  }
  let model = match map.get("model") {
    Some(String(value)) =>
      if value == "" {
        raise LlmError::BadRequest(message="model 不能为空")
      } else {
        value
      }
    _ => raise LlmError::BadRequest(message="缺少 model")
  }
  let messages = match map.get("messages") {
    Some(Array(items)) => items
    _ => raise LlmError::BadRequest(message="缺少 messages")
  }
  let tools = match map.get("tools") {
    Some(Array(items)) => items
    _ => []
  }
  let stream = match map.get("stream") {
    Some(True) => true
    _ => false
  }
  (model, messages, tools, stream)
}

///|
/// 把 `ChatResult` 转成 OpenAI 兼容响应体。
pub fn chat_payload(result : ChatResult, model : String) -> Json {
  let message : Map[String, Json] = Map([
    ("role", Json::string("assistant")),
    ("content", Json::string(result.content)),
  ])
  if result.tool_calls.length() > 0 {
    message["tool_calls"] = Json::array(result.tool_calls)
  }
  Json::object({
    "id": Json::string("chatcmpl-yanxin"),
    "object": Json::string("chat.completion"),
    "model": Json::string(model),
    "choices": Json::array([
      Json::object({
        "index": Json::number(0.0),
        "message": Json::object(message),
        "finish_reason": Json::string(result.finish_reason),
      }),
    ]),
    "usage": Json::object({
      "prompt_tokens": Json::number(result.input_tokens.to_double()),
      "completion_tokens": Json::number(result.output_tokens.to_double()),
      "total_tokens": Json::number(
        (result.input_tokens + result.output_tokens).to_double(),
      ),
    }),
  })
}

///|
/// 取请求头里的归属信息（`x-yanxin-agent` / `x-yanxin-task`）。
fn header_text(request : @http.Request, name : String) -> String {
  match request.headers.get(@http.CaseInsensitiveString(name)) {
    Some(value) => value
    None => ""
  }
}

///|
/// 从流式分片里取上游回报的 usage（OpenAI `stream_options.include_usage` 的末片）。
/// 两个字段都可能缺，缺的交给调用方估算。
fn chunk_usage(chunk : Json) -> (Int32?, Int32?) {
  let fields = json_map(chunk)
  let usage = match fields.get("usage") {
    Some(Object(usage)) => usage
    _ => return (None, None)
  }
  let input = match usage.get("prompt_tokens") {
    Some(Number(value, ..)) => Some(value.to_int())
    _ =>
      match usage.get("input_tokens") {
        Some(Number(value, ..)) => Some(value.to_int())
        _ => None
      }
  }
  let output = match usage.get("completion_tokens") {
    Some(Number(value, ..)) => Some(value.to_int())
    _ =>
      match usage.get("output_tokens") {
        Some(Number(value, ..)) => Some(value.to_int())
        _ => None
      }
  }
  (input, output)
}

///|
/// embeddings 响应里的输入 token 数（OpenAI 用 prompt_tokens，部分上游只给 total_tokens）。
fn embedding_tokens(payload : Json) -> Int32 {
  let fields = json_map(payload)
  let usage = match fields.get("usage") {
    Some(Object(usage)) => usage
    _ => return 0
  }
  match usage.get("prompt_tokens") {
    Some(Number(value, ..)) => value.to_int()
    _ =>
      match usage.get("total_tokens") {
        Some(Number(value, ..)) => value.to_int()
        _ => 0
      }
  }
}

///|
/// 把一个归一化分片包成 OpenAI 兼容 SSE 帧。
/// 分片本身已是 `{"choices": [...]}` 时保留 choices（补 index / finish_reason）；
/// 是裸 delta（`{"content":"..."}`）时退回旧包装方式。
fn sse_chunk_of(payload : Json, model : String) -> String {
  let fields = json_map(payload)
  let choices : Array[Json] = match fields.get("choices") {
    Some(Array(items)) => {
      let out : Array[Json] = []
      for item in items {
        match item {
          Object(choice) => {
            let map = choice.copy()
            if map.get("index") is None {
              map["index"] = Json::number(0.0)
            }
            if map.get("finish_reason") is None {
              map["finish_reason"] = Json::null()
            }
            out.push(Json::object(map))
          }
          _ => out.push(item)
        }
      }
      out
    }
    _ =>
      [
        Json::object({
          "index": Json::number(0.0),
          "delta": payload,
          "finish_reason": Json::null(),
        }),
      ]
  }
  let chunk : Map[String, Json] = Map([
    ("id", Json::string("chatcmpl-yanxin")),
    ("object", Json::string("chat.completion.chunk")),
    ("model", Json::string(model)),
    ("choices", Json::array(choices)),
  ])
  match fields.get("usage") {
    Some(usage) => chunk["usage"] = usage
    None => ()
  }
  "data: " + Json::object(chunk).stringify() + "\n\n"
}

///|
/// 把流式分片转成 SSE 文本（含 `[DONE]`）。
pub fn stream_sse(payloads : Array[String], model : String) -> String {
  let out = StringBuilder()
  for payload_text in payloads {
    let payload = @json.parse(payload_text) catch { _ => Json::null() }
    out.write_string(sse_chunk_of(payload, model))
  }
  out.write_string("data: [DONE]\n\n")
  out.to_string()
}

///|
async fn acquire_slot(limiter : Limiter?) -> Unit {
  match limiter {
    Some(slot) => slot.acquire()
    None => ()
  }
}

///|
fn release_slot(limiter : Limiter?) -> Unit {
  match limiter {
    Some(slot) => slot.release()
    None => ()
  }
}

///|
/// 处理 `/v1/embeddings`：限流、路由、usage（成功与失败都记）。
async fn serve_embeddings(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  db : @storage.Db?,
  conn : @http.ServerConnection,
  model : String,
  input : Json,
  limiter : Limiter?,
  agent_id : String,
  task_id : String,
) -> Unit {
  acquire_slot(limiter)
  defer release_slot(limiter)
  let started_ms = @env.now()
  let outcome = embeddings_with_route_ex(
    config, key_lookup, model, input,
  ) catch {
    RouteFailure(error~, provider~, model~) => {
      record_usage_call(
        db,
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
      error_response(conn, 502, "Bad Gateway", LlmError::message(error))
      return
    }
  }
  let (payload, provider, upstream_model) = outcome
  record_usage_call(
    db,
    started_ms,
    agent_id,
    task_id,
    provider,
    upstream_model,
    embedding_tokens(payload),
    0,
    "ok",
    "",
  )
  json_response(conn, 200, "OK", payload)
}

///|
/// 处理 `/v1/chat/completions` 非流式：限流、路由、usage（成功与失败都记）。
async fn serve_chat(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  db : @storage.Db?,
  conn : @http.ServerConnection,
  model : String,
  request : ChatRequest,
  limiter : Limiter?,
  agent_id : String,
  task_id : String,
) -> Unit {
  acquire_slot(limiter)
  defer release_slot(limiter)
  let started_ms = @env.now()
  let outcome = chat_with_route_ex(
    config, key_lookup, model, request,
  ) catch {
    RouteFailure(error~, provider~, model~) => {
      record_usage_call(
        db,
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
      error_response(conn, 502, "Bad Gateway", LlmError::message(error))
      return
    }
  }
  let (result, provider, upstream_model) = outcome
  record_usage_call(
    db,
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
  json_response(conn, 200, "OK", chat_payload(result, model))
}

///|
/// 处理 `/v1/chat/completions` 流式：真流式边读上游边写 SSE。
///
/// 一旦上游返回 200，就立刻向下游发响应头；每个上游分片归一化后立刻写出并 flush，
/// 下游断开（写失败）时返回 `Stop`，停止继续读上游。usage 在结束时按真实耗时与
/// 命中 provider / 上游模型记账；下游中途断开记 `aborted / CLIENT_GONE`，
/// 上游中途失败记 `error`。
async fn serve_chat_stream(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  db : @storage.Db?,
  conn : @http.ServerConnection,
  model : String,
  request : ChatRequest,
  limiter : Limiter?,
  agent_id : String,
  task_id : String,
) -> Unit {
  acquire_slot(limiter)
  defer release_slot(limiter)
  let started_ms = @env.now()
  let prompt_text = Json::array(request.messages).stringify()
  let content = StringBuilder()
  let mut response_started = false
  let mut client_gone = false
  let mut input_tokens : Int32? = None
  let mut output_tokens : Int32? = None
  let outcome = chat_with_route_events(
    config,
    key_lookup,
    model,
    request,
    async fn() noraise {
      response_started = true
      let headers : Map[@http.CaseInsensitiveString, String] = Map([])
      headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
      headers[@http.CaseInsensitiveString("cache-control")] = "no-cache"
      let failed = try {
        conn.send_response(200, "OK", extra_headers=headers)
        false
      } catch {
        _ => true
      }
      if failed {
        client_gone = true
        StreamCtl::Stop
      } else {
        StreamCtl::Continue
      }
    },
    async fn(payload) noraise {
      let chunk = @json.parse(payload) catch { _ => Json::null() }
      let delta = delta_of(chunk)
      if delta.content != "" {
        content.write_string(delta.content)
      }
      let (input, output) = chunk_usage(chunk)
      match input {
        Some(value) => input_tokens = Some(value)
        None => ()
      }
      match output {
        Some(value) => output_tokens = Some(value)
        None => ()
      }
      let failed = try {
        conn.write(@utf8.encode(sse_chunk_of(chunk, model)))
        conn.flush()
        false
      } catch {
        _ => true
      }
      if failed {
        client_gone = true
        StreamCtl::Stop
      } else {
        StreamCtl::Continue
      }
    },
  ) catch {
    RouteFailure(error~, provider~, model~) => {
      record_usage_call(
        db,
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
      if !response_started {
        error_response(conn, 502, "Bad Gateway", LlmError::message(error))
      } else {
        let note = Json::object({
          "error": Json::object({
            "message": Json::string(LlmError::message(error)),
            "type": Json::string(LlmError::error_code(error)),
          }),
        })
        conn.write(@utf8.encode("data: " + note.stringify() + "\n\n")) catch {
          _ => ()
        }
        conn.end_response() catch { _ => () }
      }
      return
    }
  }
  let (_, provider, upstream_model) = outcome
  let tail_failed = try {
    conn.write(@utf8.encode("data: [DONE]\n\n"))
    conn.flush()
    false
  } catch {
    _ => true
  }
  if tail_failed {
    client_gone = true
  }
  conn.end_response() catch { _ => () }
  let input = match input_tokens {
    Some(value) => value
    None => estimate_tokens(prompt_text)
  }
  let output = match output_tokens {
    Some(value) => value
    None => estimate_tokens(content.to_string())
  }
  record_usage_call(
    db,
    started_ms,
    agent_id,
    task_id,
    provider,
    upstream_model,
    input,
    output,
    if client_gone { "aborted" } else { "ok" },
    if client_gone { "CLIENT_GONE" } else { "" },
  )
}

///|
/// 网关 HTTP 请求处理入口：按路径分发。
/// `key_lookup` 把 provider 的 key_ref 解析成真实 key（由调用方从 vault 提供）。
/// 归属信息从请求头 `x-yanxin-agent` / `x-yanxin-task` 读取，写进 usage。
pub async fn handle_request(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  db : @storage.Db?,
  request : @http.Request,
  conn : @http.ServerConnection,
  limiter? : Limiter,
) -> Unit {
  let path = request.path
  let agent_id = header_text(request, "x-yanxin-agent")
  let task_id = header_text(request, "x-yanxin-task")
  match classify_path(path) {
    Models => {
      json_response(conn, 200, "OK", models_payload(config))
      return
    }
    Embeddings => {
      let body_text = conn.read_all() catch { _ => "" }
      let body = @json.parse(body_text.text()) catch {
        _ => {
          error_response(conn, 400, "Bad Request", "请求体不是合法 JSON")
          return
        }
      }
      let (model, input) = parse_embeddings_request(body) catch {
        error => {
          error_response(conn, 400, "Bad Request", LlmError::message(error))
          return
        }
      }
      if !has_model_alias(config, model) {
        record_usage_call(
          db,
          @env.now(),
          agent_id,
          task_id,
          "",
          model,
          0,
          0,
          "error",
          "UNKNOWN_MODEL",
        )
        error_response(
          conn,
          400,
          "Bad Request",
          "未知模型别名：" + model,
          error_type="unknown_model",
        )
        return
      }
      serve_embeddings(
        config,
        key_lookup,
        db,
        conn,
        model,
        input,
        limiter,
        agent_id,
        task_id,
      )
      return
    }
    NotFound(_) => {
      error_response(conn, 404, "Not Found", "未知路径：" + path)
      return
    }
    ChatCompletions => ()
  }
  if path == "/v1/chat/completions" {
    let body_text = conn.read_all() catch { _ => "" }
    let body = @json.parse(body_text.text()) catch {
      _ => {
        error_response(conn, 400, "Bad Request", "请求体不是合法 JSON")
        return
      }
    }
    let (model, messages, tools, stream) = parse_chat_request(body) catch {
      error => {
        error_response(conn, 400, "Bad Request", LlmError::message(error))
        return
      }
    }
    if !has_model_alias(config, model) {
      record_usage_call(
        db,
        @env.now(),
        agent_id,
        task_id,
        "",
        model,
        0,
        0,
        "error",
        "UNKNOWN_MODEL",
      )
      error_response(
        conn,
        400,
        "Bad Request",
        "未知模型别名：" + model,
        error_type="unknown_model",
      )
      return
    }
    let chat_request = ChatRequest::new(model)
      .with_messages(messages)
      .with_tools(tools)
    if stream {
      serve_chat_stream(
        config,
        key_lookup,
        db,
        conn,
        model,
        chat_request,
        limiter,
        agent_id,
        task_id,
      )
      return
    }
    serve_chat(
      config,
      key_lookup,
      db,
      conn,
      model,
      chat_request,
      limiter,
      agent_id,
      task_id,
    )
    return
  }
}

///|
/// 路径分发：把请求路径映射为处理种类。
pub(all) enum RouteKind {
  Models
  ChatCompletions
  Embeddings
  NotFound(String)
}

///|
pub fn classify_path(path : String) -> RouteKind {
  if path == "/v1/models" {
    RouteKind::Models
  } else if path == "/v1/chat/completions" {
    RouteKind::ChatCompletions
  } else if path == "/v1/embeddings" {
    RouteKind::Embeddings
  } else {
    RouteKind::NotFound(path)
  }
}
