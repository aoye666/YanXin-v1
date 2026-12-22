///|
/// A2A 远端 Agent 配置：`config.yml` 的 `a2a.agents[i]`。
pub(all) struct A2aAgentConfig {
  name : String
  base_url : String
  enabled : Bool
  token : String
}

///|
pub fn parse_a2a_agents(root : Json) -> Array[A2aAgentConfig] {
  let root_map = obj(root)
  let a2a = obj(root_map.get("a2a") |> Option::unwrap_or(Json::null()))
  let out : Array[A2aAgentConfig] = []
  for item in arr(a2a, "agents") {
    let fields = obj(item)
    let name = text(fields, "name")
    if name == "" {
      continue
    }
    out.push({
      name,
      base_url: text(fields, "base_url"),
      enabled: match fields.get("enabled") {
        Some(False) => false
        _ => true
      },
      token: text(fields, "token"),
    })
  }
  out
}

///|
pub fn a2a_agent_to_json(config : A2aAgentConfig) -> Json {
  Json::object({
    "name": Json::string(config.name),
    "base_url": Json::string(config.base_url),
    "enabled": Json::boolean(config.enabled),
    "token": Json::string(config.token),
    "agent_card_url": Json::string(agent_card_url(config.base_url)),
  })
}

///|
/// Agent Card 的标准位置。
pub fn agent_card_url(base_url : String) -> String {
  let base = if base_url.has_suffix("/") {
    base_url[:base_url.length() - 1].to_owned()
  } else {
    base_url
  }
  base + "/.well-known/agent-card.json"
}

///|
/// A2A 的 JSON-RPC 端点就是 base_url 本身。
pub fn rpc_url(base_url : String) -> String {
  base_url
}
