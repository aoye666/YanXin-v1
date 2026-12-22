///|
/// 真·流式：用 `@http.post_stream` 增量读上游 SSE，边读边回调，
/// 而不是先读完整包再回放。供控制台对话页与网关 HTTP 层做逐字输出。
///
/// 三层：
/// - `chat_stream_events`：事件版，每个归一化分片回调一次（网关 HTTP 层用）；
/// - `chat_stream_cb`：内容版，只回调内容 / 思维链增量，工具调用在结尾合并返回；
/// - `chat_with_route_events` / `chat_with_route_stream_cb` / `chat_stream_provider_cb`：
///   带路由 / key 解析的版本。

///|
/// 流式回调的返回值：`Stop` 表示下游已经断开，别再读上游（白烧 token）。
pub(all) enum StreamCtl {
  Continue
  Stop
}

///|
/// 处理一行 SSE：归一化 → 回调 `on_event`；工具调用分片顺手收集。
/// 返回回调给出的控制信号（`Stop` 时调用方应立刻停止读上游）。
async fn emit_event(
  adapter : &ProviderAdapter,
  line : String,
  on_event : async (String) -> StreamCtl noraise,
  tool_fragments : Array[Json],
) -> StreamCtl noraise {
  match parse_sse_line(line) {
    Some(payload) =>
      match adapter.normalize_stream_payload(payload) {
        Some(norm) => {
          let ctl = on_event(norm)
          let chunk = @json.parse(norm) catch { _ => Json::null() }
          let delta = delta_of(chunk)
          if delta.tool_call_json != "" {
            tool_fragments.push(
              @json.parse(delta.tool_call_json) catch {
                _ => Json::null()
              },
            )
          }
          ctl
        }
        None => StreamCtl::Continue
      }
    None => StreamCtl::Continue
  }
}

///|
priv enum StreamResult {
  StreamOk(Array[Json])
  StreamErr(LlmError)
}

///|
/// 超时包装：整个流式调用（连接 / 请求 / 读完分片 / 回调）受 `timeout_ms` 约束；
/// 超时按 `LlmError::Timeout` 返回，并取消上游读取、释放连接。
pub async fn chat_stream_events(
  base_url : String,
  api_key : String,
  request : ChatRequest,
  model : String,
  on_open : async () -> StreamCtl noraise,
  on_event : async (String) -> StreamCtl noraise,
  timeout_ms~ : Int32 = 60000,
  protocol~ : String = "openai",
) -> Array[Json] raise LlmError {
  let outcome : StreamResult? = @async.with_timeout_opt(timeout_ms, () => {
    let calls = chat_stream_events_inner(
      base_url,
      api_key,
      request,
      model,
      on_open,
      on_event,
      protocol~,
    ) catch {
      error => return StreamResult::StreamErr(error)
    }
    StreamResult::StreamOk(calls)
  }) catch {
    _ =>
      raise LlmError::Upstream(
        message="上游流式调用异常",
        status=0,
        retryable=true,
      )
  }
  match outcome {
    Some(StreamResult::StreamOk(calls)) => calls
    Some(StreamResult::StreamErr(error)) => raise error
    None => raise LlmError::Timeout(message="上游流式请求超时")
  }
}

///|
async fn chat_stream_events_inner(
  base_url : String,
  api_key : String,
  request : ChatRequest,
  model : String,
  on_open : async () -> StreamCtl noraise,
  on_event : async (String) -> StreamCtl noraise,
  protocol~ : String = "openai",
) -> Array[Json] raise LlmError {
  let adapter = adapter_for(Protocol::parse(protocol))
  let (url, headers, body) = adapter.chat_endpoint(
    base_url,
    api_key,
    request,
    model,
    true,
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
  let tool_fragments : Array[Json] = []
  match on_open() {
    StreamCtl::Continue => ()
    StreamCtl::Stop => return merge_tool_call_deltas(tool_fragments)
  }
  // 按字节切行：`read_some` 的分界可能落在多字节字符中间，
  // 先整块解码再切行会把这一块整个丢掉（中文内容尤其容易踩到）。
  let mut pending : Bytes = b""
  for ;; {
    let chunk = client.read_some(max_len=4096) catch {
      _ =>
        raise LlmError::Upstream(
          message="读取上游流中断",
          status=0,
          retryable=true,
        )
    }
    match chunk {
      None => break
      Some(bytes) => {
        pending = pending + bytes
        for ;; {
          match pending.find(b"\n") {
            None => break
            Some(index) => {
              let line = @utf8.decode(pending[:index]) catch { _ => "" }
              pending = pending[index + 1:].to_owned()
              match emit_event(adapter, line, on_event, tool_fragments) {
                StreamCtl::Continue => ()
                StreamCtl::Stop =>
                  return merge_tool_call_deltas(tool_fragments)
              }
            }
          }
        }
      }
    }
  }
  if pending.length() > 0 {
    let line = @utf8.decode(pending) catch { _ => "" }
    match emit_event(adapter, line, on_event, tool_fragments) {
      StreamCtl::Continue => ()
      StreamCtl::Stop => return merge_tool_call_deltas(tool_fragments)
    }
  }
  merge_tool_call_deltas(tool_fragments)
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
  chat_stream_events(
    base_url,
    api_key,
    request,
    model,
    fn() { StreamCtl::Continue },
    fn(payload) {
      let chunk = @json.parse(payload) catch { _ => Json::null() }
      let delta = delta_of(chunk)
      if delta.reasoning != "" {
        on_think(delta.reasoning)
      }
      if delta.content != "" {
        on_chunk(delta.content)
      }
      StreamCtl::Continue
    },
    timeout_ms~,
    protocol~,
  )
}

///|
/// 带路由 / key 解析的事件版流式调用。
/// 返回 (合并后的工具调用, 实际命中的 provider 名, 上游模型名)；
/// 失败抛 `RouteFailure`（含最后一次尝试的 provider / 模型）。
///
/// 关键语义：**一旦 `on_open` 触发就不再回退到下一个候选**。
/// 上游已经接受请求、下游响应头也发出去了，再换 provider 重来会让下游
/// 收到两段拼接的流。只有「上游还没接受」（连接失败 / 非 200）才按候选顺序回退。
pub async fn chat_with_route_events(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
  on_open : async () -> StreamCtl noraise,
  on_event : async (String) -> StreamCtl noraise,
) -> (Array[Json], String, String) raise RouteFailure {
  let route = resolve_route(config, alias_name) catch {
    _ =>
      raise RouteFailure::RouteFailure(
        error=LlmError::NoAdapter(model=alias_name),
        provider="",
        model=alias_name,
      )
  }
  let attempts = attempt_limit(config)
  let mut opened = false
  let mut last : RouteFailure? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    if key == "" {
      last = Some(
        RouteFailure::RouteFailure(
          error=missing_key_error(provider.key_ref),
          provider=provider_name,
          model~,
        ),
      )
      continue
    }
    for attempt = 0; attempt < attempts; attempt = attempt + 1 {
      wait_provider_rate_limit(config, provider_name)
      let calls = chat_stream_events(
        provider.base_url,
        key,
        request,
        model,
        async fn() noraise {
          opened = true
          on_open()
        },
        on_event,
        timeout_ms=config.governance.timeout_ms,
        protocol=provider.protocol,
      ) catch {
        error => {
          let failure = RouteFailure::RouteFailure(
            error~,
            provider=provider_name,
            model~,
          )
          if opened {
            raise failure
          }
          last = Some(failure)
          if LlmError::retryable(error) && attempt + 1 < attempts {
            @async.sleep(backoff_ms(config.governance.retry_base_ms, attempt))
            continue
          } else {
            break
          }
        }
      }
      return (calls, provider_name, model)
    }
  }
  match last {
    Some(failure) => raise failure
    None =>
      raise RouteFailure::RouteFailure(
        error=LlmError::NoAdapter(model=alias_name),
        provider="",
        model=alias_name,
      )
  }
}

///|
/// 带路由 / key 解析的增量流式调用（按候选 provider 顺序，首个成功即用）。
///
/// 回调签名不变；底层走 `chat_with_route_events`，
/// 所以「上游已接受后不再回退」在这里同样生效，不会把两个 provider 的输出拼在一起。
pub async fn chat_with_route_stream_cb(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
  on_chunk : (String) -> Unit,
  on_think~ : (String) -> Unit = fn(_) {  },
) -> Array[Json] raise LlmError {
  let (calls, _, _) = chat_with_route_events(
    config,
    key_lookup,
    alias_name,
    request,
    fn() { StreamCtl::Continue },
    fn(payload) {
      let chunk = @json.parse(payload) catch { _ => Json::null() }
      let delta = delta_of(chunk)
      if delta.reasoning != "" {
        on_think(delta.reasoning)
      }
      if delta.content != "" {
        on_chunk(delta.content)
      }
      StreamCtl::Continue
    },
  ) catch {
    RouteFailure(error~, ..) => raise error
  }
  calls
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
  if key == "" {
    raise missing_key_error(provider.key_ref)
  }
  wait_provider_rate_limit(config, provider_name)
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
