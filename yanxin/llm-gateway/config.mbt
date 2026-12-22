///|
/// 一个 provider：上游 base_url + 模型列表 + vault 里的 key 引用名。
pub struct ProviderConfig {
  name : String
  base_url : String
  key_ref : String
  models : Array[String]
  protocol : String
  rate_limit : Int32
}

///|
/// 一个模型别名：有序候选列表，按顺序尝试。
pub struct ModelAlias {
  alias_name : String
  candidates : Array[(String, String)]
}

///|
/// 治理参数。
pub struct Governance {
  max_attempts : Int32
  timeout_ms : Int32
  max_concurrency : Int32
  retry_base_ms : Int32
  rate_window_ms : Int32
}

///|
pub struct GatewayConfig {
  providers : Array[ProviderConfig]
  aliases : Array[ModelAlias]
  governance : Governance
  listen_host : String
  listen_port : Int32
  limiters : Map[String, RateLimiter]
}

///|
pub(all) suberror GatewayConfigError {
  GatewayConfigError(path~ : String, detail~ : String)
}

///|
fn config_error(path : String, detail : String) -> GatewayConfigError {
  GatewayConfigError::GatewayConfigError(path~, detail~)
}

///|
fn string_field(
  map : Map[String, Json],
  key : String,
  path : String,
) -> String raise GatewayConfigError {
  match map.get(key) {
    Some(String(value)) =>
      if value == "" {
        raise config_error(path + "." + key, "不能为空")
      } else {
        value
      }
    Some(_) => raise config_error(path + "." + key, "期望字符串")
    None => raise config_error(path + "." + key, "缺少字段")
  }
}

///|
fn int_field(
  map : Map[String, Json],
  key : String,
  path : String,
  default : Int32,
) -> Int32 raise GatewayConfigError {
  match map.get(key) {
    Some(Number(value, ..)) => value.to_int()
    Some(_) => raise config_error(path + "." + key, "期望数字")
    None => default
  }
}

///|
fn object_field(map : Map[String, Json], key : String) -> Map[String, Json]? {
  match map.get(key) {
    Some(Object(inner)) => Some(inner)
    _ => None
  }
}

///|
fn array_field(map : Map[String, Json], key : String) -> Array[Json]? {
  match map.get(key) {
    Some(Array(items)) => Some(items)
    _ => None
  }
}

///|
fn looks_like_secret(value : String) -> Bool {
  value.has_prefix("sk-") || value.length() > 40
}

///|
/// 解析网关配置。key 必须是 vault 引用名，写明文会被拒绝。
pub fn parse_gateway_config(
  root : Json,
) -> GatewayConfig raise GatewayConfigError {
  let map = match root {
    Object(map) => map
    _ => raise config_error("$", "期望对象")
  }
  let llm = match object_field(map, "llm") {
    Some(value) => value
    None => raise config_error("llm", "缺少字段")
  }
  let providers : Array[ProviderConfig] = []
  match array_field(llm, "providers") {
    Some(items) =>
      for index, item in items {
        let path = "llm.providers[\{index}]"
        let fields = match item {
          Object(fields) => fields
          _ => raise config_error(path, "期望对象")
        }
        let name = string_field(fields, "name", path)
        let base_url = string_field(fields, "base_url", path)
        let key_ref = string_field(fields, "key_ref", path)
        if looks_like_secret(key_ref) {
          raise config_error(
            path + ".key_ref",
            "看起来是明文密钥；请填 vault 引用名",
          )
        }
        let models : Array[String] = []
        match array_field(fields, "models") {
          Some(values) =>
            for value in values {
              match value {
                String(text) => models.push(text)
                _ =>
                  raise config_error(path + ".models", "期望字符串数组")
              }
            }
          None => raise config_error(path + ".models", "缺少字段")
        }
        // 协议可选，缺省 openai（OpenAI 兼容，覆盖绝大多数中转网关）。
        let protocol = match fields.get("protocol") {
          Some(String(value)) if value != "" => value
          _ => "openai"
        }
        let rate_limit = int_field(fields, "rate_limit", path, 0)
        providers.push({
          name,
          base_url,
          key_ref,
          models,
          protocol,
          rate_limit,
        })
      }
    None => raise config_error("llm.providers", "缺少字段")
  }
  let aliases : Array[ModelAlias] = []
  match object_field(llm, "models") {
    Some(model_map) =>
      for alias_name, value in model_map {
        let path = "llm.models." + alias_name
        let items = match value {
          Array(items) => items
          _ => raise config_error(path, "期望候选数组")
        }
        let candidates : Array[(String, String)] = []
        for index, item in items {
          let item_path = "\{path}[\{index}]"
          let fields = match item {
            Object(fields) => fields
            _ => raise config_error(item_path, "期望对象")
          }
          let provider = string_field(fields, "provider", item_path)
          let model = string_field(fields, "model", item_path)
          candidates.push((provider, model))
        }
        if candidates.length() == 0 {
          raise config_error(path, "至少一个候选")
        }
        aliases.push({ alias_name, candidates, })
      }
    None => raise config_error("llm.models", "缺少字段")
  }
  let governance_map = match object_field(llm, "governance") {
    Some(value) => value
    None => Map([])
  }
  let governance : Governance = {
    max_attempts: int_field(governance_map, "max_attempts", "llm.governance", 3),
    timeout_ms: int_field(governance_map, "timeout_ms", "llm.governance", 60000),
    max_concurrency: int_field(
      governance_map, "max_concurrency", "llm.governance", 4,
    ),
    retry_base_ms: int_field(
      governance_map, "retry_base_ms", "llm.governance", 500,
    ),
    rate_window_ms: int_field(
      governance_map, "rate_limit_window_ms", "llm.governance", 60000,
    ),
  }
  let gateway_map = match object_field(map, "gateway") {
    Some(value) => value
    None => Map([])
  }
  let listen_host = match gateway_map.get("host") {
    Some(String(value)) => value
    _ => "127.0.0.1"
  }
  let listen_port = int_field(gateway_map, "port", "gateway", 38100)
  // 每个 provider 一把限流器（rate_limit > 0 才建；0 表示不限流）。
  let limiters : Map[String, RateLimiter] = Map([])
  let window = if governance.rate_window_ms < 1 {
    60000
  } else {
    governance.rate_window_ms
  }
  for provider in providers {
    if provider.rate_limit > 0 {
      limiters[provider.name] = RateLimiter::new(
        provider.rate_limit,
        window_ms=window,
      )
    }
  }
  { providers, aliases, governance, listen_host, listen_port, limiters }
}

///|
/// 校验别名引用的 provider 都存在。
pub fn validate_references(
  config : GatewayConfig,
) -> Unit raise GatewayConfigError {
  let names : Map[String, Unit] = Map([])
  for provider in config.providers {
    names[provider.name] = ()
  }
  for alias_entry in config.aliases {
    for candidate in alias_entry.candidates {
      let (provider_name, _) = candidate
      if names.get(provider_name) is None {
        raise config_error(
          "llm.models." + alias_entry.alias_name,
          "引用了不存在的 provider：\{provider_name}",
        )
      }
    }
  }
}
