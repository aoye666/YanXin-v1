///|
/// 上游模型发现：按协议 GET 各自的 /models，带各自的鉴权头。
///
/// 为什么需要它：让用户在控制台「发现模型」后勾选要接入的模型，
/// 而不是手敲逗号分隔的模型名（容易拼错、也不知道上游到底有哪些）。
///
/// 协议差异（URL / 鉴权头 / 响应形状）由 dispatch.mbt 分发：
/// - `openai` / `openai-responses`：`Authorization: Bearer <key>`，`{data:[{id}]}`
/// - `anthropic`：`x-api-key` + `anthropic-version: 2023-06-01`，`{data:[{id}]}`
/// - `google`：`x-goog-api-key`，`{models:[{name:"models/xxx"}]}`（去前缀、过滤）

///|
/// 从 /models 响应里抽取模型 id 列表（OpenAI / Anthropic / Responses 形状）。
///
/// 兼容两种形状：标准的 `{data:[{id}]}`，以及个别上游直接返回 `[{id}]`。
pub fn parse_model_ids(body : Json) -> Array[String] {
  let items = match body {
    Object(map) =>
      match map.get("data") {
        Some(Array(list)) => list
        _ => []
      }
    Array(list) => list
    _ => []
  }
  let out : Array[String] = []
  for item in items {
    match item {
      Object(fields) =>
        match fields.get("id") {
          Some(String(id)) if id != "" => out.push(id)
          _ => ()
        }
      String(id) if id != "" => out.push(id)
      _ => ()
    }
  }
  out
}

///|
/// 一次 GET 调用的内部结果（与 openai.mbt 的 HttpOutcome 同构，
/// 用枚举把错误收敛成值，避免 async 闭包的 Error 类型外泄）。
priv enum ModelsOutcome {
  ModelsOk(Int32, String)
  ModelsFailed(LlmError)
}

///|
/// 非 raise 的 GET 包装：内部吞掉所有错误（含取消），只回枚举。
/// 与 openai.mbt 的 http_post_json 同一手法——raise 函数不能直接调
/// 带隐式 Error 的 with_timeout_opt，必须经这层收敛。
async fn http_get_models(
  url : String,
  headers : Map[@http.CaseInsensitiveString, String],
  timeout_ms : Int32,
) -> ModelsOutcome {
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    let (response, data) = @http.get(url, headers~) catch {
      _ =>
        return ModelsOutcome::ModelsFailed(
          LlmError::Upstream(
            message="网络请求失败：\{url}",
            status=0,
            retryable=true,
          ),
        )
    }
    let text = data.text() catch { _ => "" }
    ModelsOutcome::ModelsOk(response.code, text)
  })
  match outcome {
    Some(value) => value
    None =>
      ModelsOutcome::ModelsFailed(
        LlmError::Timeout(message="上游请求超时"),
      )
  }
}

///|
/// 拉取上游模型列表。网络失败 / 非 200 / 超时抛 `LlmError`。
pub async fn list_models(
  base_url : String,
  api_key : String,
  protocol~ : String = "openai",
  timeout_ms~ : Int32 = 15000,
) -> Array[String] raise LlmError {
  guard base_url != "" else {
    raise LlmError::BadRequest(message="base_url 不能为空")
  }
  let adapter = adapter_for(Protocol::parse(protocol))
  let url = adapter.models_endpoint(base_url)
  let headers = adapter.models_auth_headers(api_key)
  let outcome = http_get_models(url, headers, timeout_ms) catch {
    _ =>
      ModelsOutcome::ModelsFailed(
        LlmError::Upstream(
          message="HTTP 调用异常",
          status=0,
          retryable=true,
        ),
      )
  }
  let (status, text) = match outcome {
    ModelsOutcome::ModelsOk(code, body) => (code, body)
    ModelsOutcome::ModelsFailed(error) => raise error
  }
  if status != 200 {
    raise error_from_status(status, text)
  }
  let parsed = @json.parse(text) catch {
    _ =>
      raise LlmError::Upstream(
        message="上游响应不是 JSON",
        status~,
        retryable=false,
      )
  }
  adapter.parse_models_reply(parsed)
}
