///|
/// 注册 HTTP 工具：`http_get`（**危险**，出网必须过审批门）。
///
/// 参数：`url`（必填）、`headers`（可选对象）、`timeout_ms`（默认 30s）。
/// 返回：`{ok, result: {status, body}}`。
pub fn register_http_tools(registry : ToolRegistry) -> Unit {
  registry.upsert(
    Tool::new(
      "http_get",
      "发起 HTTP GET 请求（危险，出网）",
      Dangerous,
      async fn(args) {
        let url = arg_string(args, "url")
        guard url != "" else { raise tool_error("url 不能为空") }
        guard url.has_prefix("http://") || url.has_prefix("https://") else {
          raise tool_error("只支持 http/https URL：\{url}")
        }
        let timeout_ms = arg_int(args, "timeout_ms", default=30_000)
        let headers : Map[@http.CaseInsensitiveString, String] = Map([])
        match args {
          Object(map) =>
            match map.get("headers") {
              Some(Object(values)) =>
                for key, value in values {
                  match value {
                    String(text) =>
                      headers[@http.CaseInsensitiveString(key)] = text
                    _ => ()
                  }
                }
              _ => ()
            }
          _ => ()
        }
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let pair = @http.get(url, headers~) catch {
            _ => return err_result("请求失败：\{url}")
          }
          let (response, body) = pair
          ok_result(
            Json::object({
              "status": Json::number(response.code.to_double()),
              "body": Json::string(body.text()),
            }),
          )
        })
        match outcome {
          Some(result) => result
          None => raise tool_error("请求超时（\{timeout_ms}ms）")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"url\":{\"type\":\"string\"},\"headers\":{\"type\":\"object\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"url\"]}",
    ),
  )
}
