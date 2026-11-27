///|
/// 拼接路径片段。首版只承诺 Linux 语义；Windows 在 platform 层单独实现。
pub fn join(parts : Array[String]) -> String {
  let mut out = ""
  for part in parts {
    if part == "" {
      continue
    }
    if part.has_prefix("/") {
      out = part
    } else if out == "" {
      out = part
    } else if out.has_suffix("/") {
      out = out + part
    } else {
      out = out + "/" + part
    }
  }
  out
}

///|
/// 默认数据目录：Linux 用 `$HOME/.yanxin`。找不到 HOME 时退回当前目录下的 `.yanxin`。
pub fn default_data_dir() -> String {
  match @env.get_env_var("HOME") {
    Some(home) => if home == "" { ".yanxin" } else { join([home, ".yanxin"]) }
    None => ".yanxin"
  }
}

///|
/// 一个部署实例的目录坐标。所有路径都由 data_dir 派生，不散落在代码里。
pub struct DataDirs {
  root : String
  config_file : String
  agents_dir : String
  data_dir : String
  db_file : String
  plugins_dir : String
  logs_dir : String
  backups_dir : String
  run_dir : String
}

///|
/// 由根目录构造完整目录坐标。
pub fn data_dirs(root : String) -> DataDirs {
  DataDirs::{
    root,
    config_file: join([root, "config.yml"]),
    agents_dir: join([root, "agents"]),
    data_dir: join([root, "data"]),
    db_file: join([root, "data", "yanxin.db"]),
    plugins_dir: join([root, "plugins"]),
    logs_dir: join([root, "logs"]),
    backups_dir: join([root, "backups"]),
    run_dir: join([root, "run"]),
  }
}

///|
/// Agent 目录：每个 Agent 一个自包含文件夹。
pub fn agent_dir(dirs : DataDirs, agent_id : String) -> String {
  join([dirs.agents_dir, agent_id])
}

///|
/// Agent 的配置文件。
pub fn agent_config_file(dirs : DataDirs, agent_id : String) -> String {
  join([agent_dir(dirs, agent_id), "config.yml"])
}

///|
/// 进程间 socket 路径。
pub fn socket_path(dirs : DataDirs, name : String) -> String {
  join([dirs.run_dir, name + ".sock"])
}
