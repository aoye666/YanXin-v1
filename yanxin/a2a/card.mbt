///|
/// A2A Agent Card（`.well-known/agent-card.json`）。
///
/// 只保留对本项目有用的字段：名字、描述、服务地址、版本、能力位、技能。
/// 其余字段（签名、扩展、认证方案）暂不建模，解析时忽略。
pub(all) struct AgentCard {
  name : String
  description : String
  url : String
  version : String
  protocol_version : String
  streaming : Bool
  skills : Array[(String, String)]
}

///|
pub fn AgentCard::new(
  name : String,
  description : String,
  url : String,
  skills~ : Array[(String, String)] = [],
) -> AgentCard {
  {
    name,
    description,
    url,
    version: "0.1.0",
    protocol_version: "0.2.5",
    streaming: false,
    skills,
  }
}

///|
pub fn AgentCard::to_json(self : AgentCard) -> Json {
  let skill_items : Array[Json] = []
  for skill in self.skills {
    let (id, description) = skill
    skill_items.push(
      Json::object({
        "id": Json::string(id),
        "name": Json::string(id),
        "description": Json::string(description),
        "tags": Json::array([Json::string("chat")]),
      }),
    )
  }
  Json::object({
    "name": Json::string(self.name),
    "description": Json::string(self.description),
    "url": Json::string(self.url),
    "version": Json::string(self.version),
    "protocolVersion": Json::string(self.protocol_version),
    "capabilities": Json::object({
      "streaming": Json::boolean(self.streaming),
      "pushNotifications": Json::boolean(false),
    }),
    "defaultInputModes": Json::array([Json::string("text/plain")]),
    "defaultOutputModes": Json::array([Json::string("text/plain")]),
    "skills": Json::array(skill_items),
  })
}

///|
/// 解析远端 Agent Card。
pub fn parse_agent_card(json : Json) -> AgentCard raise A2aError {
  let fields = obj(json)
  let name = text(fields, "name")
  guard name != "" else { raise a2a_error("Agent Card 缺少 name") }
  let skills : Array[(String, String)] = []
  for item in arr(fields, "skills") {
    let skill = obj(item)
    let id = match text(skill, "id") {
      "" => text(skill, "name")
      value => value
    }
    if id != "" {
      skills.push((id, text(skill, "description")))
    }
  }
  let capabilities = obj(
    fields.get("capabilities") |> Option::unwrap_or(Json::null()),
  )
  {
    name,
    description: text(fields, "description"),
    url: text(fields, "url"),
    version: match text(fields, "version") {
      "" => "0.0.0"
      value => value
    },
    protocol_version: match text(fields, "protocolVersion") {
      "" => text(fields, "protocol_version")
      value => value
    },
    streaming: match capabilities.get("streaming") {
      Some(True) => true
      _ => false
    },
    skills,
  }
}

///|
/// 从 A2A 响应里抽取文本：兼容 `result.parts`（Message）与
/// `result.artifacts[].parts`（Task）两种形状，part 支持 `kind`/`type` 两种字段名。
pub fn extract_text(value : Json) -> String {
  let fields = obj(value)
  let out = StringBuilder()
  // Message: parts 直接在 result 上
  for part in arr(fields, "parts") {
    out.write_string(part_text(part))
  }
  // Task: artifacts[].parts
  for artifact in arr(fields, "artifacts") {
    for part in arr(obj(artifact), "parts") {
      out.write_string(part_text(part))
    }
  }
  out.to_string()
}

///|
fn part_text(part : Json) -> String {
  let fields = obj(part)
  match fields.get("text") {
    Some(String(value)) => value
    _ => ""
  }
}
