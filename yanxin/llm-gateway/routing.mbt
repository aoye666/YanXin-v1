///|
/// 路由解析：把别名解析为有序候选列表。
pub struct Route {
  alias_name : String
  candidates : Array[(String, String)]
}

///|
/// 路由调用失败：带上最后一次尝试的 provider / 上游模型，
/// 调用方（网关 HTTP 层）用它给失败的那次调用记 usage。
/// `provider` 为空串表示没有任何候选被真正尝试（例如别名解析不出来）。
pub(all) suberror RouteFailure {
  RouteFailure(error~ : LlmError, provider~ : String, model~ : String)
}

///|
pub(all) suberror RouteError {
  RouteError(message~ : String)
}

///|
fn route_error(message : String) -> RouteError {
  RouteError::RouteError(message~)
}

///|
/// 从配置里找别名；未找到报错。
pub fn resolve_route(
  config : GatewayConfig,
  name : String,
) -> Route raise RouteError {
  for entry in config.aliases {
    if entry.alias_name == name {
      return { alias_name: name, candidates: entry.candidates.copy(), }
    }
  }
  raise route_error("未知模型别名：\{name}")
}

///|
/// 判断错误是否值得重试：429 / 5xx / 网络类。
pub fn is_retryable_status(status : Int32) -> Bool {
  status == 429 || status == 408 || (status >= 500 && status <= 599)
}

///|
/// 计算第 n 次重试的退避毫秒（指数，带上限）。
pub fn backoff_ms(base : Int32, attempt : Int32, cap~ : Int32 = 30000) -> Int32 {
  let mut value = base
  let mut i = 0
  while i < attempt {
    value = value * 2
    if value >= cap {
      return cap
    }
    i = i + 1
  }
  value
}
