///|
/// 协议分发的底层实现：chat 请求三元组 / 响应解析 / 流式归一化 / 模型发现。
/// 调用方（chat_once、chat_stream、list_models）通过 `ProviderAdapter` trait 调用，
/// 不再在调用处按 `Protocol` 写 match（spec Code Style 1）。

///|
/// 按协议构造 chat 请求：(url, headers, body)。
/// stream=true 时 OpenAI/Responses/Anthropic 在 body 里带 stream，
/// Gemini 换 :streamGenerateContent?alt=sse 路径。
fn dispatch_chat_endpoint(
  protocol : Protocol,
  base_url : String,
  api_key : String,
  request : ChatRequest,
  model : String,
  stream~ : Bool = false,
) -> (String, Map[@http.CaseInsensitiveString, String], String) {
  let effective = if stream && protocol != Google {
    { ..request, stream: true, }
  } else {
    request
  }
  match protocol {
    OpenAi =>
      (
        trim_base(base_url) + "/chat/completions",
        json_headers(api_key),
        build_chat_body(effective, model).stringify(),
      )
    OpenAiResponses =>
      (
        trim_base(base_url) + "/responses",
        json_headers(api_key),
        build_responses_body(effective, model).stringify(),
      )
    Anthropic =>
      (
        trim_base(base_url) + "/messages",
        anthropic_headers(api_key),
        build_anthropic_body(effective, model).stringify(),
      )
    Google =>
      (
        gemini_chat_url(base_url, model, stream~),
        gemini_headers(api_key),
        build_gemini_body(request).stringify(),
      )
  }
}

///|
/// 按协议解析非流式响应。
fn dispatch_parse_reply(
  protocol : Protocol,
  body : Json,
  prompt_text : String,
) -> ChatResult raise LlmError {
  match protocol {
    OpenAi => parse_chat_response(body, prompt_text)
    OpenAiResponses => parse_responses_reply(body, prompt_text)
    Anthropic => parse_anthropic_reply(body, prompt_text)
    Google => parse_gemini_reply(body, prompt_text)
  }
}

///|
/// 把一条 SSE 负载归一成 OpenAI 形状分片字符串；None 表示跳过。
/// OpenAI 兼容协议原样透传（保持既有行为）。
fn dispatch_normalize_stream_payload(
  protocol : Protocol,
  payload : String,
) -> String? {
  match protocol {
    OpenAi => Some(payload)
    _ => {
      let event = @json.parse(payload) catch { _ => return None }
      let chunk = match protocol {
        OpenAiResponses => responses_stream_chunk(event)
        Anthropic => anthropic_stream_chunk(event)
        Google => gemini_stream_chunk(event)
        OpenAi => Some(event)
      }
      match chunk {
        Some(value) => Some(value.stringify())
        None => None
      }
    }
  }
}

///|
fn dispatch_models_endpoint(protocol : Protocol, base_url : String) -> String {
  match protocol {
    Google => gemini_base(base_url) + "/models"
    _ => trim_base(base_url) + "/models"
  }
}

///|
fn dispatch_models_auth_headers(
  protocol : Protocol,
  api_key : String,
) -> Map[@http.CaseInsensitiveString, String] {
  match protocol {
    Anthropic => anthropic_headers(api_key)
    Google => gemini_headers(api_key)
    _ => json_headers(api_key)
  }
}

///|
fn dispatch_parse_models_reply(
  protocol : Protocol,
  body : Json,
) -> Array[String] {
  match protocol {
    Google => parse_gemini_model_ids(body)
    _ => parse_model_ids(body)
  }
}

///|
/// 按协议构造模型发现 URL（兼容入口，内部走 adapter）。
pub fn models_endpoint(protocol : Protocol, base_url : String) -> String {
  adapter_for(protocol).models_endpoint(base_url)
}

///|
/// 按协议构造模型发现鉴权头（兼容入口，内部走 adapter）。
pub fn models_auth_headers(
  protocol : Protocol,
  api_key : String,
) -> Map[@http.CaseInsensitiveString, String] {
  adapter_for(protocol).models_auth_headers(api_key)
}
