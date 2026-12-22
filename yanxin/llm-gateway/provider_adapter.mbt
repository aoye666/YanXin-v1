///|
/// 统一 provider 适配器 trait（spec Code Style 1）。
///
/// 原先调用方按 `Protocol` 写 match / 分支；现在协议差异都收进适配器实现，
/// 调用方只依赖 trait（`adapter_for(proto)`），新增 provider 类型时改这里即可。
pub trait ProviderAdapter {
  /// 规范协议名（`openai` / `openai-responses` / `anthropic` / `google`）。
  fn protocol_name(Self) -> String

  /// 构造 chat 请求三元组：(url, headers, body)。
  fn chat_endpoint(
    Self,
    base_url : String,
    api_key : String,
    request : ChatRequest,
    model : String,
    stream : Bool,
  ) -> (String, Map[@http.CaseInsensitiveString, String], String)

  /// 解析非流式响应。
  fn parse_reply(
    Self,
    body : Json,
    prompt_text : String,
  ) -> ChatResult raise LlmError

  /// 把一条上游 SSE 负载归一成 OpenAI 形状；None 表示跳过。
  fn normalize_stream_payload(Self, payload : String) -> String?

  /// 模型发现 URL。
  fn models_endpoint(Self, base_url : String) -> String

  /// 模型发现鉴权头。
  fn models_auth_headers(
    Self,
    api_key : String,
  ) -> Map[@http.CaseInsensitiveString, String]

  /// 解析模型发现响应。
  fn parse_models_reply(Self, body : Json) -> Array[String]
}

///|
priv struct OpenAiAdapter {}

///|
priv struct OpenAiResponsesAdapter {}

///|
priv struct AnthropicAdapter {}

///|
priv struct GoogleAdapter {}

///|
impl ProviderAdapter for OpenAiAdapter with fn protocol_name(_self) {
  "openai"
}

///|
impl ProviderAdapter for OpenAiAdapter with fn chat_endpoint(
  _self,
  base_url,
  api_key,
  request,
  model,
  stream,
) {
  dispatch_chat_endpoint(OpenAi, base_url, api_key, request, model, stream~)
}

///|
impl ProviderAdapter for OpenAiAdapter with fn parse_reply(
  _self,
  body,
  prompt_text,
) {
  dispatch_parse_reply(OpenAi, body, prompt_text)
}

///|
impl ProviderAdapter for OpenAiAdapter with fn normalize_stream_payload(
  _self,
  payload,
) {
  dispatch_normalize_stream_payload(OpenAi, payload)
}

///|
impl ProviderAdapter for OpenAiAdapter with fn models_endpoint(
  _self,
  base_url,
) {
  dispatch_models_endpoint(OpenAi, base_url)
}

///|
impl ProviderAdapter for OpenAiAdapter with fn models_auth_headers(
  _self,
  api_key,
) {
  dispatch_models_auth_headers(OpenAi, api_key)
}

///|
impl ProviderAdapter for OpenAiAdapter with fn parse_models_reply(_self, body) {
  dispatch_parse_models_reply(OpenAi, body)
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn protocol_name(_self) {
  "openai-responses"
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn chat_endpoint(
  _self,
  base_url,
  api_key,
  request,
  model,
  stream,
) {
  dispatch_chat_endpoint(
    OpenAiResponses,
    base_url,
    api_key,
    request,
    model,
    stream~,
  )
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn parse_reply(
  _self,
  body,
  prompt_text,
) {
  dispatch_parse_reply(OpenAiResponses, body, prompt_text)
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn normalize_stream_payload(
  _self,
  payload,
) {
  dispatch_normalize_stream_payload(OpenAiResponses, payload)
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn models_endpoint(
  _self,
  base_url,
) {
  dispatch_models_endpoint(OpenAiResponses, base_url)
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn models_auth_headers(
  _self,
  api_key,
) {
  dispatch_models_auth_headers(OpenAiResponses, api_key)
}

///|
impl ProviderAdapter for OpenAiResponsesAdapter with fn parse_models_reply(
  _self,
  body,
) {
  dispatch_parse_models_reply(OpenAiResponses, body)
}

///|
impl ProviderAdapter for AnthropicAdapter with fn protocol_name(_self) {
  "anthropic"
}

///|
impl ProviderAdapter for AnthropicAdapter with fn chat_endpoint(
  _self,
  base_url,
  api_key,
  request,
  model,
  stream,
) {
  dispatch_chat_endpoint(Anthropic, base_url, api_key, request, model, stream~)
}

///|
impl ProviderAdapter for AnthropicAdapter with fn parse_reply(
  _self,
  body,
  prompt_text,
) {
  dispatch_parse_reply(Anthropic, body, prompt_text)
}

///|
impl ProviderAdapter for AnthropicAdapter with fn normalize_stream_payload(
  _self,
  payload,
) {
  dispatch_normalize_stream_payload(Anthropic, payload)
}

///|
impl ProviderAdapter for AnthropicAdapter with fn models_endpoint(
  _self,
  base_url,
) {
  dispatch_models_endpoint(Anthropic, base_url)
}

///|
impl ProviderAdapter for AnthropicAdapter with fn models_auth_headers(
  _self,
  api_key,
) {
  dispatch_models_auth_headers(Anthropic, api_key)
}

///|
impl ProviderAdapter for AnthropicAdapter with fn parse_models_reply(
  _self,
  body,
) {
  dispatch_parse_models_reply(Anthropic, body)
}

///|
impl ProviderAdapter for GoogleAdapter with fn protocol_name(_self) {
  "google"
}

///|
impl ProviderAdapter for GoogleAdapter with fn chat_endpoint(
  _self,
  base_url,
  api_key,
  request,
  model,
  stream,
) {
  dispatch_chat_endpoint(Google, base_url, api_key, request, model, stream~)
}

///|
impl ProviderAdapter for GoogleAdapter with fn parse_reply(
  _self,
  body,
  prompt_text,
) {
  dispatch_parse_reply(Google, body, prompt_text)
}

///|
impl ProviderAdapter for GoogleAdapter with fn normalize_stream_payload(
  _self,
  payload,
) {
  dispatch_normalize_stream_payload(Google, payload)
}

///|
impl ProviderAdapter for GoogleAdapter with fn models_endpoint(
  _self,
  base_url,
) {
  dispatch_models_endpoint(Google, base_url)
}

///|
impl ProviderAdapter for GoogleAdapter with fn models_auth_headers(
  _self,
  api_key,
) {
  dispatch_models_auth_headers(Google, api_key)
}

///|
impl ProviderAdapter for GoogleAdapter with fn parse_models_reply(
  _self,
  body,
) {
  dispatch_parse_models_reply(Google, body)
}

///|
/// 按协议取适配器（trait 对象）。调用方用它请求统一接口。
pub fn adapter_for(protocol : Protocol) -> &ProviderAdapter {
  match protocol {
    OpenAi => OpenAiAdapter::{ } as &ProviderAdapter
    OpenAiResponses => OpenAiResponsesAdapter::{ } as &ProviderAdapter
    Anthropic => AnthropicAdapter::{ } as &ProviderAdapter
    Google => GoogleAdapter::{ } as &ProviderAdapter
  }
}
