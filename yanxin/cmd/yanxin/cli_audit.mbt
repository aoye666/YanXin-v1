///|
/// CLI 管理操作的审计落点：`<data-dir>/audit.jsonl`。
///
/// spec（foundation Boundaries-Always）要求「所有管理操作进审计日志」。
/// 这里只记录命令行层面的动作摘要：命令名、脱敏后的参数、结果与时间戳；
/// 密钥类参数（`--app-secret` / `--password` / `--token` / `--key` 等）的值
/// 一律用 `***` 占位，绝不原样落盘。

///|
/// 判断一个参数名是否是密钥类开关（值不能进审计）。
fn cli_flag_is_sensitive(flag : String) -> Bool {
  let lower = flag.to_lower()
  lower.contains("secret") ||
  lower.contains("password") ||
  lower.contains("passwd") ||
  lower.contains("token") ||
  lower.contains("api_key") ||
  lower.contains("apikey") ||
  lower.contains("api-key") ||
  lower.contains("credential") ||
  lower == "--key" ||
  lower.has_suffix("_key") ||
  lower.has_suffix("-key")
}

///|
/// 把一个 `--flag=value` 形式的参数按需脱敏；没有 `=` 或不是开关时原样返回。
fn cli_redact_arg(arg : String) -> String {
  match arg.find("=") {
    Some(index) => {
      if arg.has_prefix("-") {
        let (name, _) = arg.split_at(index)
        let flag_name = name.to_owned()
        if cli_flag_is_sensitive(flag_name) {
          flag_name + "=***"
        } else {
          arg
        }
      } else {
        arg
      }
    }
    None => arg
  }
}

///|
/// 参数摘要脱敏：独立开关后的值替换成 `***`，`--flag=value` 按名字判断。
fn redact_cli_args(args : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    if arg.has_prefix("-") && cli_flag_is_sensitive(arg) {
      match arg.find("=") {
        Some(_) => out.push(cli_redact_arg(arg))
        None => {
          out.push(arg)
          if i + 1 < args.length() {
            out.push("***")
            i = i + 1
          }
        }
      }
    } else {
      out.push(cli_redact_arg(arg))
    }
    i = i + 1
  }
  out
}

///|
/// 取命令名之后的参数（去掉 argv[0] 与子命令本身）。
fn cli_args_tail(args : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let mut i = 2
  while i < args.length() {
    out.push(args[i])
    i = i + 1
  }
  out
}

///|
/// 构造一条 CLI 审计事件。`event` 固定为 `cli.<command>`。
fn cli_audit_event(
  command : String,
  params : Array[String],
  ok : Bool,
  detail : String,
) -> Json {
  let args_json : Array[Json] = []
  for arg in redact_cli_args(params) {
    args_json.push(Json::string(arg))
  }
  Json::object({
    "event": Json::string("cli." + command),
    "command": Json::string(command),
    "args": Json::array(args_json),
    "ok": Json::boolean(ok),
    "result": Json::string(if ok { "ok" } else { "error" }),
    "detail": Json::string(detail),
    "at_ms": Json::number(@env.now().to_double()),
  })
}

///|
/// 追加一条 CLI 审计事件；审计是旁路证据链，写失败不影响命令结果。
///
/// `args` 传完整 argv（含程序名与子命令），这里自动裁到命令参数再脱敏。
async fn append_cli_audit(
  root : String,
  command : String,
  args : Array[String],
  ok : Bool,
  detail~ : String = "",
) -> Unit noraise {
  let event = cli_audit_event(command, cli_args_tail(args), ok, detail)
  // 数据目录可能还没建（init 失败路径）；审计落不了地就放弃，不掩盖原错误。
  @fs.mkdir(root, recursive=true, allow_exist=true) catch { _ => () }
  let log = @audit.AuditLog::new(@platform.join([root, "audit.jsonl"]))
  @audit.AuditLog::append(log, event) catch { _ => () }
}
