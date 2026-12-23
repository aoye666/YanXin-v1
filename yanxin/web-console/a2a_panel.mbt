///|
/// A2A 远端 Agent 管理：读写 `config.yml` 的 `a2a.agents`，
/// 「测试连接」= 拉一次对方的 `/.well-known/agent-card.json` 并回显卡片信息。

///|
async fn load_a2a(data_dir : String) -> Array[@a2a.A2aAgentConfig] {
  let root = load_root(data_dir)
  @a2a.parse_a2a_agents(root)
}

///|
pub async fn list_a2a_agents(data_dir : String) -> Array[Json] {
  let out : Array[Json] = []
  for agent in load_a2a(data_dir) {
    out.push(@a2a.a2a_agent_to_json(agent))
  }
  out
}

///|
/// 保存（新增 / 更新）一个远端 Agent。
///
/// 更新时不会把已配好的共享 token 抹掉：入参 `token` 为空就沿用旧值
/// （页面上没有 token 输入框，不能让「改一下 base_url」顺手把鉴权丢了）。
pub async fn save_a2a_agent(
  data_dir : String,
  name : String,
  base_url : String,
  enabled : Bool,
  token~ : String = "",
) -> ConfigResult {
  guard name != "" else { return ConfigErr("名称不能为空") }
  guard base_url != "" else { return ConfigErr("base_url 不能为空") }
  guard base_url.has_prefix("http://") || base_url.has_prefix("https://") else {
    return ConfigErr("base_url 必须以 http:// 或 https:// 开头")
  }
  let root = load_root(data_dir)
  let merged = root_map(root)
  let a2a = match merged.get("a2a") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  let existing = match a2a.get("agents") {
    Some(Array(list)) => list
    _ => []
  }
  let next : Array[Json] = []
  let mut old_token = ""
  for item in existing {
    let item_name = match item {
      Object(fields) =>
        match fields.get("name") {
          Some(String(value)) => value
          _ => ""
        }
      _ => ""
    }
    if item_name != name {
      next.push(item)
    } else {
      old_token = match item {
        Object(fields) => json_text(fields, "token")
        _ => ""
      }
    }
  }
  let token_value = if token != "" { token } else { old_token }
  let entry = Json::object({
    "name": Json::string(name),
    "base_url": Json::string(base_url),
    "enabled": Json::boolean(enabled),
    "token": Json::string(token_value),
  })
  next.push(entry)
  a2a["agents"] = Json::array(next)
  merged["a2a"] = Json::object(a2a)
  @config.save_yaml_file(config_path(data_dir), Json::object(merged)) catch {
    _ => return ConfigErr("写入 config.yml 失败")
  }
  ConfigOk(Json::array(next))
}

///|
pub async fn delete_a2a_agent(data_dir : String, name : String) -> ConfigResult {
  let root = load_root(data_dir)
  let merged = root_map(root)
  let a2a = match merged.get("a2a") {
    Some(Object(inner)) => inner
    _ => return ConfigErr("配置里没有 a2a 段")
  }
  let existing = match a2a.get("agents") {
    Some(Array(list)) => list
    _ => []
  }
  let next : Array[Json] = []
  let mut removed = false
  for item in existing {
    let item_name = match item {
      Object(fields) =>
        match fields.get("name") {
          Some(String(value)) => value
          _ => ""
        }
      _ => ""
    }
    if item_name == name {
      removed = true
    } else {
      next.push(item)
    }
  }
  if !removed {
    return ConfigErr("没有这个 A2A Agent：\{name}")
  }
  a2a["agents"] = Json::array(next)
  merged["a2a"] = Json::object(a2a)
  @config.save_yaml_file(config_path(data_dir), Json::object(merged)) catch {
    _ => return ConfigErr("写入 config.yml 失败")
  }
  ConfigOk(Json::array(next))
}

///|
/// 测试连接：拉 Agent Card。
pub async fn test_a2a_agent(data_dir : String, name : String) -> ConfigResult {
  let agents = load_a2a(data_dir)
  let mut target : @a2a.A2aAgentConfig? = None
  for agent in agents {
    if agent.name == name {
      target = Some(agent)
    }
  }
  let agent = match target {
    Some(value) => value
    None => return ConfigErr("没有这个 A2A Agent：\{name}")
  }
  let card = @a2a.fetch_agent_card(agent.base_url) catch {
    _ => return ConfigErr("拉取 Agent Card 失败：\{agent.base_url}")
  }
  ConfigOk(card.to_json())
}
