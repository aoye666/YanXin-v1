///|
/// 群聊增强插件的 sidecar 实现（Y7）。
///
/// - `event/dispatch` 的 `group.member.archive` 消费 channel-gateway 的群成员档案，
///   补充互动统计后按群记忆桶写回；
/// - `group.message` 学习梗 / 黑话 / 表情，并更新该群成员画像；
/// - `call_tool` 暴露 `group_culture` / `group_member` / `group_learn` 三个工具；
/// - 不直连渠道数据库、不自己做消息收发或记忆存储，全部走 `sidecar.Host`。
pub struct GroupPlugin {
  culture : GroupCulture
  members : Map[String, MemberProfile]
  mut host : &@sidecar.Host?
  mut initialized : Bool
}

///|
pub fn GroupPlugin::new() -> GroupPlugin {
  {
    culture: GroupCulture::new(),
    members: Map([]),
    host: None,
    initialized: false,
  }
}

///|
async fn GroupPlugin::flush_culture(
  self : GroupPlugin,
  group_id : String,
) -> Unit noraise {
  match self.host {
    Some(host) => {
      let _ = write_culture(host, group_id, self.culture)
    }
    None => ()
  }
}

///|
async fn GroupPlugin::flush_member(
  self : GroupPlugin,
  group_id : String,
  profile : MemberProfile,
) -> Unit noraise {
  match self.host {
    Some(host) => {
      let _ = write_member(host, group_id, profile)
    }
    None => ()
  }
}

///|
pub impl @sidecar.Plugin for GroupPlugin with init(self, config, host) {
  let _ = config
  self.host = Some(host)
  self.initialized = true
}

///|
pub impl @sidecar.Plugin for GroupPlugin with start(self, background, host) {
  let _ = background
  guard self.initialized else {
    raise @sidecar.sidecar_error("群聊插件在 plugin/init 之前不能 start")
  }
  self.host = Some(host)
}

///|
pub impl @sidecar.Plugin for GroupPlugin with stop(self) {
  self.host = None
}

///|
pub impl @sidecar.Plugin for GroupPlugin with health(self) {
  Json::object({
    "status": Json::string("healthy"),
    "members": Json::number(self.members.length().to_double()),
    "phrases": Json::number(self.culture.top_phrases(limit=1000).length().to_double()),
    "emojis": Json::number(self.culture.top_emojis(limit=1000).length().to_double()),
    "initialized": Json::boolean(self.initialized),
  })
}

///|
pub impl @sidecar.Plugin for GroupPlugin with manifest(self) {
  build_manifest()
}

///|
pub impl @sidecar.Plugin for GroupPlugin with tools(self) {
  [
    @sidecar.ToolSpec::new(
      "group_culture",
      "查看群文化（梗 / 黑话 / 常用表情）",
      risk="read",
      parameters=#|{"type":"object","properties":{"group_id":{"type":"string"}}},
    ),
    @sidecar.ToolSpec::new(
      "group_member",
      "查看群成员画像（含频道档案与互动统计）",
      risk="read",
      parameters=#|{"type":"object","properties":{"channel":{"type":"string"},"group_id":{"type":"string"},"user_id":{"type":"string"}},"required":["group_id","user_id"]},
    ),
    @sidecar.ToolSpec::new(
      "group_learn",
      "从一条群消息学习梗与表情并写进群记忆桶",
      risk="write",
      parameters=#|{"type":"object","properties":{"group_id":{"type":"string"},"content":{"type":"string"}},"required":["group_id","content"]},
    ),
  ]
}

///|
pub impl @sidecar.Plugin for GroupPlugin with call_tool(self, name, args) {
  let group_id = @sidecar.json_string(args, "group_id")
  match name {
    "group_culture" => self.culture.to_json()
    "group_member" => {
      let channel = @sidecar.json_string(args, "channel")
      let user_id = @sidecar.json_string(args, "user_id")
      match self.members.get(group_key(channel, group_id, user_id)) {
        Some(profile) => profile.to_json()
        None => Json::object({ "found": Json::boolean(false) })
      }
    }
    "group_learn" => {
      let content = @sidecar.json_string(args, "content")
      self.culture.learn_message(content)
      let _ = self.flush_culture(group_id)
      self.culture.to_json()
    }
    _ => raise @sidecar.sidecar_error("未知群聊工具：\{name}")
  }
}

///|
/// 核心推送的群事件：
/// - `group.member.archive`：`data.members` 是 channel-gateway 群成员档案数组；
/// - `group.message`：`data.{channel, group_id, user_id, content, timestamp_ms}`。
pub impl @sidecar.Plugin for GroupPlugin with on_event(self, event, data) {
  match event {
    "group.member.archive" => {
      let archive = match @sidecar.json_field(data, "members") {
        Array(items) => items
        _ => []
      }
      let now_ms = @sidecar.json_double(data, "now_ms")
      upsert_gateway_profiles(self.members, archive, now_ms~)
      let written = match self.host {
        Some(host) => write_profiles(host, self.members)
        None => false
      }
      Json::object({
        "ok": Json::boolean(true),
        "handled": Json::boolean(true),
        "members": Json::number(self.members.length().to_double()),
        "written": Json::boolean(written),
      })
    }
    "group.message" => {
      let channel = @sidecar.json_string(data, "channel")
      let group_id = @sidecar.json_string(data, "group_id")
      let user_id = @sidecar.json_string(data, "user_id")
      let content = @sidecar.json_string(data, "content")
      let now_ms = @sidecar.json_double(data, "timestamp_ms")
      self.culture.learn_message(content)
      if user_id != "" && group_id != "" {
        let key = group_key(channel, group_id, user_id)
        let profile = match self.members.get(key) {
          Some(existing) => existing
          None => {
            let created = MemberProfile::new(
              user_id,
              channel=channel,
              group_id=group_id,
            )
            self.members[key] = created
            created
          }
        }
        profile.update(nickname="", now_ms=now_ms)
        let _ = self.flush_member(group_id, profile)
      }
      let _ = self.flush_culture(group_id)
      Json::object({
        "ok": Json::boolean(true),
        "handled": Json::boolean(true),
        "emojis": Json::number(
          self.culture.top_emojis(limit=1000).length().to_double(),
        ),
      })
    }
    _ =>
      Json::object({
        "ok": Json::boolean(true),
        "handled": Json::boolean(false),
        "event": Json::string(event),
      })
  }
}

///|
/// 以 sidecar 方式启动群聊插件。
pub async fn run_plugin(socket_path : String) -> Unit raise Error {
  @sidecar.run(GroupPlugin::new(), socket_path)
}
