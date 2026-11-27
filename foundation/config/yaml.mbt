///|
/// 配置错误：带文件/字段路径和可读原因。
pub(all) suberror ConfigError {
  ConfigError(path~ : String, detail~ : String)
}

///|
fn config_error(path : String, detail : String) -> ConfigError {
  ConfigError::ConfigError(path~, detail~)
}

///|
/// 解析 YAML 文本为 JSON。
pub fn parse_yaml(
  text : String,
  source~ : String = "<string>",
) -> Json raise ConfigError {
  @moonyaml.loads(text) catch {
    _ => raise config_error(source, "YAML 解析失败")
  }
}

///|
/// 读取并解析 YAML 配置文件。
pub async fn load_yaml_file(path : String) -> Json raise ConfigError {
  let text = @fs.read_file(path) catch {
    _ => raise config_error(path, "文件读取失败")
  }
  let content = text.text() catch {
    _ => raise config_error(path, "文件不是 UTF-8")
  }
  parse_yaml(content, source=path)
}
