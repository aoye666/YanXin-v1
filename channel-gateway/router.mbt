///|
/// 一条路由规则：按群 / 联系人覆盖默认 Agent。
pub struct RouteRule {
  kind : String
  target_id : String
  agent : String
}

///|
pub fn RouteRule::new(
  kind : String,
  target_id : String,
  agent : String,
) -> RouteRule {
  { kind, target_id, agent, }
}

///|
/// 配置驱动路由：账号默认 Agent + 按群 / 联系人覆盖。
pub struct Router {
  default_agent : String
  rules : Array[RouteRule]
}

///|
pub fn Router::new(default_agent : String) -> Router {
  { default_agent, rules: [], }
}

///|
pub fn Router::add_rule(self : Router, rule : RouteRule) -> Unit {
  self.rules.push(rule)
}

///|
pub fn Router::default_agent(self : Router) -> String {
  self.default_agent
}

///|
/// 解析目标 Agent：先匹配具体群 / 联系人规则，否则用默认 Agent。
pub fn Router::resolve(
  self : Router,
  scene : MessageScene,
  target_id : String,
) -> String {
  let kind = match scene {
    Private => "private"
    Group => "group"
  }
  for rule in self.rules {
    if rule.kind == kind && rule.target_id == target_id {
      return rule.agent
    }
  }
  self.default_agent
}

///|
/// 从配置 JSON 构造：
/// `{"default_agent":"a","rules":[{"kind":"group","target_id":"1","agent":"b"}]}`
pub fn Router::from_json(value : Json) -> Router raise ChannelError {
  let map = match value {
    Object(map) => map
    _ => raise channel_error("路由配置不是对象")
  }
  let default_agent = match map.get("default_agent") {
    Some(String(text)) => text
    _ => raise channel_error("路由配置缺少 default_agent")
  }
  let router = Router::new(default_agent)
  match map.get("rules") {
    Some(Array(items)) =>
      for item in items {
        router.add_rule(
          RouteRule::new(
            json_string(item, "kind"),
            json_string(item, "target_id"),
            json_string(item, "agent"),
          ),
        )
      }
    _ => ()
  }
  router
}
