///|
/// 注册 shell 工具：一次性命令（**危险**，必须过审批门）。
///
/// 参数：`cmd`（必填）、`cwd`（可选，工作区内）、`timeout_ms`（默认 30s）。
/// 返回：`{ok, result: {exit_code, stdout, stderr, cwd}}`。
pub fn register_shell_tools(registry : ToolRegistry, sandbox : Sandbox) -> Unit {
  registry.upsert(
    Tool::new(
      "shell",
      "执行一次性 shell 命令（危险）",
      Dangerous,
      async fn(args) {
        let cmd = arg_string(args, "cmd")
        guard cmd != "" else { raise tool_error("cmd 不能为空") }
        let cwd = arg_string(args, "cwd", default=".")
        let resolved_cwd = sandbox.resolve(cwd) catch { e => raise e }
        let timeout_ms = arg_int(args, "timeout_ms", default=30_000)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let collected = @proc.collect_output(
            "/bin/sh",
            ["-c", cmd],
            cwd=resolved_cwd,
          ) catch {
            _ => return err_result("命令执行失败")
          }
          let (code, stdout, stderr) = collected
          ok_result(
            Json::object({
              "exit_code": Json::number(code.to_double()),
              "stdout": Json::string(stdout.text()),
              "stderr": Json::string(stderr.text()),
              "cwd": Json::string(resolved_cwd),
            }),
          )
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("命令超时（\{timeout_ms}ms）")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"cmd\":{\"type\":\"string\"},\"cwd\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"cmd\"]}",
    ),
  )
}
