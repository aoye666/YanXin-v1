///|
/// 上游协议。网关对外统一说 OpenAI 兼容，对上游按各自原生协议说话：
/// - `openai`：Chat Completions（OpenAI 兼容，含各类中转网关）
/// - `openai-responses`：OpenAI Responses（新协议，POST /responses）
/// - `anthropic`：Anthropic Messages（POST /messages）
/// - `google`：Google Gemini（models/<model>:generateContent）
#derive(Eq, Debug)
pub(all) enum Protocol {
  OpenAi
  OpenAiResponses
  Anthropic
  Google
}

///|
pub extend Protocol with Eq::{not_equal, equal}

///|
pub extend Protocol with @debug.Debug::{to_repr}

///|
/// 解析协议名。未知值回落 OpenAi（兼容旧配置）；
/// 常见别名也认：gemini→google、claude→anthropic、responses→openai-responses。
pub fn Protocol::parse(name : String) -> Protocol {
  match name.trim().to_owned().to_lower() {
    "openai-responses" | "openai_responses" | "responses" => OpenAiResponses
    "anthropic" | "claude" => Anthropic
    "google" | "gemini" | "google-gemini" => Google
    _ => OpenAi
  }
}

///|
/// 规范协议名（写配置 / 回显用）。
pub fn Protocol::name(self : Protocol) -> String {
  match self {
    OpenAi => "openai"
    OpenAiResponses => "openai-responses"
    Anthropic => "anthropic"
    Google => "google"
  }
}

///|
/// 是否已知协议名（含别名）；控制台保存前用它校验，未知直接拒绝。
pub fn is_known_protocol(name : String) -> Bool {
  match name.trim().to_owned().to_lower() {
    "openai"
    | "openai-responses"
    | "openai_responses"
    | "responses"
    | "anthropic"
    | "claude"
    | "google"
    | "gemini"
    | "google-gemini" => true
    _ => false
  }
}

///|
/// 四个规范协议名（前端下拉 / 文档用）。
pub fn known_protocol_names() -> Array[String] {
  ["openai", "openai-responses", "anthropic", "google"]
}
