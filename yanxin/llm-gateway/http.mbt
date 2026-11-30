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
/// 把流式分片转成 SSE 文本（含 `[DONE]`）。
pub fn stream_sse(payloads : Array[String], model : String) -> String {
  let out = StringBuilder()
  for payload in payloads {
    let chunk = Json::object({
      "id": Json::string("chatcmpl-yanxin"),
      "object": Json::string("chat.completion.chunk"),
      "model": Json::string(model),
      "choices": Json::array([
        Json::object({
          "index": Json::number(0.0),
          "delta": @json.parse(payload) catch {
            _ => Json::null()
          },
          "finish_reason": Json::null(),
        }),
      ]),
    })
    out.write_string("data: " + chunk.stringify() + "\n\n")
  }
  out.write_string("data: [DONE]\n\n")
  out.to_string()
}

///|
/// 网关 HTTP 请求处理入口：按路径分发。
/// `key_lookup` 把 provider 的 key_ref 解析成真实 key（由调用方从 vault 提供）。
pub async fn handle_request(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  db : @storage.Db?,
  request : @http.Request,
  conn : @http.ServerConnection,
  limiter? : Limiter,
) -> Unit {
  let path = request.path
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
        error_response(
          conn,
          400,
          "Bad Request",
          "未知模型别名：" + model,
          error_type="unknown_model",
        )
        return
      }
      let payload = embeddings_with_route(config, key_lookup, model, input) catch {
        error => {
          error_response(conn, 502, "Bad Gateway", LlmError::message(error))
          return
        }
      }
      json_response(conn, 200, "OK", payload)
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
      // 流式：先把上游分片全部取回，再一次性写出 SSE。
      let payloads = chat_with_route_stream(
        config, key_lookup, model, chat_request,
      ) catch {
        error => {
          error_response(conn, 502, "Bad Gateway", LlmError::message(error))
          return
        }
      }
      let headers : Map[@http.CaseInsensitiveString, String] = Map([])
      headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
      conn.send_response(200, "OK", extra_headers=headers) catch {
        _ => return
      }
      conn.write(@utf8.encode(stream_sse(payloads, model))) catch {
        _ => ()
      }
      conn.end_response() catch {
        _ => ()
      }
      return
    }
    match limiter {
      Some(slot) => slot.acquire() catch { _ => () }
      None => ()
    }
    defer (match limiter {
      Some(slot) => slot.release()
      None => ()
    })

    let result = chat_with_route(config, key_lookup, model, chat_request) catch {
      error => {
        error_response(conn, 502, "Bad Gateway", LlmError::message(error))
        return
      }
    }
    match db {
      Some(handle) =>
        record_usage(handle, {
          at_ms: 0L,
          agent_id: "",
          task_id: "",
          provider: "",
          model,
          input_tokens: result.input_tokens,
          output_tokens: result.output_tokens,
          duration_ms: 0,
          status: "ok",
          error_code: "",
        }) catch {
          _ => ()
        }
      None => ()
    }
    json_response(conn, 200, "OK", chat_payload(result, model))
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
