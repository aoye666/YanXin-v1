///|
/// 真·流式：用 `@http.post_stream` 增量读上游 SSE，边读边回调 `on_chunk`，
/// 而不是先读完整包再回放。供控制台对话页做逐字输出。
///
/// 与 `chat_stream`（返回数组）并存：后者用于一次性聚合场景。

///|
/// 处理一行 SSE 负载：归一化 → 取内容 / 思维链增量 → 回调；工具调用分片收集。
fn emit_line(
  protocol : Protocol,
  line : String,
  on_chunk : (String) -> Unit,
  on_think : (String) -> Unit,
  tool_fragments : Array[Json],
) -> Unit {
  match parse_sse_line(line) {
    Some(payload) =>
      match normalize_stream_payload(protocol, payload) {
        Some(norm) => {
          let chunk = @json.parse(norm) catch { _ => Json::null() }
          let delta = delta_of(chunk)
          if delta.reasoning != "" {
            on_think(delta.reasoning)
          }
          if delta.content != "" {
            on_chunk(delta.content)
          }
          if delta.tool_call_json != "" {
            tool_fragments.push(
              @json.parse(delta.tool_call_json) catch {
                _ => Json::null()
              },
            )
          }
        }
        None => ()
      }
    None => ()
  }
}

///|
/// 增量流式 chat：边读上游边调 `on_chunk(内容增量)` / `on_think(思维链增量)`。
/// 返回合并后的工具调用（无工具调用时为空数组）。
pub async fn chat_stream_cb(
  base_url : String,
  api_key : String,
  request : ChatRequest,
  model : String,
  on_chunk : (String) -> Unit,
  on_think~ : (String) -> Unit = fn(_) {  },
  timeout_ms~ : Int32 = 60000,
  protocol~ : String = "openai",
) -> Array[Json] raise LlmError {
  let proto = Protocol::parse(protocol)
  let (url, headers, body) = chat_endpoint(
    proto,
    base_url,
    api_key,
    request,
    model,
    stream=true,
  )
  let client = @http.post_stream(url, headers~) catch {
    _ =>
      raise LlmError::Upstream(
        message="连接上游失败：\{url}",
        status=0,
        retryable=true,
      )
  }
  defer client.close()
  let response = try {
    client.write(@utf8.encode(body))
    client.flush()
    client.end_request()
  } catch {
    _ =>
      raise LlmError::Upstream(
        message="上游请求失败",
        status=0,
        retryable=true,
      )
  }
  if response.code != 200 {
    let text = client.read_all().text() catch { _ => "" }
    raise error_from_status(response.code, text)
  }
  let mut pending = ""
  let tool_fragments : Array[Json] = []
  for ;; {
    let chunk = client.read_some(max_len=4096) catch { _ => None }
    match chunk {
      None => break
      Some(bytes) => {
        pending = pending + (@utf8.decode(bytes) catch { _ => "" })
        for ;; {
          match pending.find("\n") {
            None => break
            Some(index) => {
              let line = pending[:index].to_owned()
              pending = pending[index + 1:].to_owned()
              emit_line(proto, line, on_chunk, on_think, tool_fragments)
            }
          }
        }
      }
    }
  }
  if pending != "" {
    emit_line(proto, pending, on_chunk, on_think, tool_fragments)
  }
  merge_tool_call_deltas(tool_fragments)
}

///|
/// 带路由 / key 解析的增量流式调用（按候选 provider 顺序，首个成功即用）。
pub async fn chat_with_route_stream_cb(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
  on_chunk : (String) -> Unit,
  on_think~ : (String) -> Unit = fn(_) {  },
) -> Array[Json] raise LlmError {
  let route = resolve_route(config, alias_name) catch {
    _ => raise LlmError::NoAdapter(model=alias_name)
  }
  let mut last_error : LlmError? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    let calls = chat_stream_cb(
      provider.base_url,
      key,
      request,
      model,
      on_chunk,
      on_think~,
      timeout_ms=config.governance.timeout_ms,
      protocol=provider.protocol,
    ) catch {
      error => {
        last_error = Some(error)
        continue
      }
    }
    return calls
  }
  match last_error {
    Some(error) => raise error
    None => raise LlmError::NoAdapter(model=alias_name)
  }
}

///|
/// 指定 provider + model 的增量流式调用（不走别名路由）。
///
/// 控制台的模型选择器直接给「上游 + 模型」，这时不需要中间别名；
/// 其余行为（协议、超时、工具分片合并）与 `chat_with_route_stream_cb` 一致。
pub async fn chat_stream_provider_cb(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  provider_name : String,
  model : String,
  request : ChatRequest,
  on_chunk : (String) -> Unit,
  on_think~ : (String) -> Unit = fn(_) {  },
) -> Array[Json] raise LlmError {
  let provider = find_provider(config, provider_name)
  let key = key_lookup(provider.key_ref)
  chat_stream_cb(
    provider.base_url,
    key,
    request,
    model,
    on_chunk,
    on_think~,
    timeout_ms=config.governance.timeout_ms,
    protocol=provider.protocol,
  )
}
