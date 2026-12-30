///|
/// 从 `config.yml` 的 `services` 列表读取子服务；缺失时返回空数组（主进程单独运行）。
pub async fn load_services(
  config_path : String,
  data_dir~ : String = "",
) -> Array[@process.ServiceSpec] {
  if !@fs.exists(config_path) {
    return []
  }
  let parsed = @config.load_yaml_file(config_path) catch { _ => return [] }
  let services : Array[@process.ServiceSpec] = []
  let map = match parsed {
    Object(map) => map
    _ => return services
  }
  match map.get("services") {
    Some(Array(items)) =>
      for item in items {
        let fields = match item {
          Object(fields) => fields
          _ => continue
        }
        let name = match fields.get("name") {
          Some(String(value)) => value
          _ => continue
        }
        let cmd = match fields.get("cmd") {
          Some(String(value)) => value
          _ => continue
        }
        let args : Array[String] = []
        match fields.get("args") {
          Some(Array(values)) =>
            for value in values {
              match value {
                String(text) => args.push(text)
                _ => ()
              }
            }
          _ => ()
        }
        // Boundaries：所有数据路径限制在主进程 --data-dir 内。
        // 配置里的 args 若已显式给 --data-dir 则不覆盖；否则由主进程注入。
        let final_args = args
        if data_dir != "" && !args.contains("--data-dir") {
          final_args.push("--data-dir")
          final_args.push(data_dir)
        }
        services.push(@process.ServiceSpec::new(name, cmd, args=final_args))
      }
    _ => ()
  }
  services
}
