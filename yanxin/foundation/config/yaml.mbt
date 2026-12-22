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

///|
/// 把 JSON 结构序列化成 YAML 文本。
///
/// 控制台改 `config.yml`（加 provider / 模型别名）时用这里：
/// 先读成 JSON、改结构、再整体写回，避免拼字符串拼出非法 YAML。
pub fn dump_yaml(value : Json) -> String {
  @moonyaml.dumps(value, indent=2)
}

///|
/// 原子写：先写临时文件再 rename，避免半个文件把网关配置写坏。
pub async fn save_yaml_file(
  path : String,
  value : Json,
) -> Unit raise ConfigError {
  let temp = path + ".tmp"
  let text = dump_yaml(value)
  @fs.write_file(
    temp,
    @utf8.encode(text),
    append=false,
    create_mode=@fs.CreateMode::OpenOrCreate,
    permission=384,
  ) catch {
    _ => raise config_error(path, "写入临时文件失败")
  }
  @fs.rename(temp, path) catch {
    _ => raise config_error(path, "替换配置文件失败")
  }
}
