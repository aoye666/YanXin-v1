///|
/// 注册文件工具：`read_file` / `write_file` / `list_dir` / `search`。
///
/// 所有路径都过 `Sandbox::resolve`——越界直接报错，不执行。
/// 每个工具都接受 `timeout_ms`（默认 30s，见 `arg_timeout_ms`），超时返回错误。
pub fn register_fs_tools(registry : ToolRegistry, sandbox : Sandbox) -> Unit {
  registry.upsert(
    Tool::new(
      "read_file",
      "读文本文件（工作区内）",
      Read,
      async fn(args) {
        let path = arg_string(args, "path")
        let resolved = sandbox.resolve(path) catch { e => raise e }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let data = @fs.read_file(resolved) catch {
            _ => return err_result("读取失败：\{path}")
          }
          ok_result(Json::string(data.text()))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("读取超时（\{timeout_ms}ms）：\{path}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"path\"]}",
    ),
  )
  registry.upsert(
    Tool::new(
      "write_file",
      "写文本文件（工作区内）",
      Write,
      async fn(args) {
        let path = arg_string(args, "path")
        let content = arg_string(args, "content")
        let resolved = sandbox.resolve(path) catch { e => raise e }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let bytes = @utf8.encode(content)
          @fs.write_file(resolved, bytes) catch {
            _ => return err_result("写入失败：\{path}")
          }
          ok_result(Json::number(bytes.length().to_double()))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("写入超时（\{timeout_ms}ms）：\{path}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"content\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"path\",\"content\"]}",
    ),
  )
  registry.upsert(
    Tool::new(
      "list_dir",
      "列目录（工作区内）",
      Read,
      async fn(args) {
        let path = arg_string(args, "path", default=".")
        let resolved = sandbox.resolve(path) catch { e => raise e }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let entries = @fs.readdir(resolved) catch {
            _ => return err_result("列目录失败：\{path}")
          }
          let items : Array[Json] = []
          for entry in entries {
            items.push(Json::string(entry))
          }
          ok_result(Json::array(items))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("列目录超时（\{timeout_ms}ms）：\{path}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}}}",
    ),
  )
  registry.upsert(
    Tool::new(
      "search",
      "在工作区内搜索文本（文件名包含 pattern）",
      Read,
      async fn(args) {
        let pattern = arg_string(args, "pattern")
        guard pattern != "" else { raise tool_error("pattern 不能为空") }
        let path = arg_string(args, "path", default=".")
        let resolved = sandbox.resolve(path) catch { e => raise e }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let entries = @fs.readdir(resolved) catch { _ => [] }
          let matches : Array[Json] = []
          for entry in entries {
            if entry.contains(pattern) {
              matches.push(Json::string(entry))
            }
          }
          ok_result(Json::array(matches))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("搜索超时（\{timeout_ms}ms）：\{path}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"pattern\":{\"type\":\"string\"},\"path\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"pattern\"]}",
    ),
  )
}
