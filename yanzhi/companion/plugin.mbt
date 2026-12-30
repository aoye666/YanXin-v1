///|
/// 陪伴插件的 sidecar 实现（Y8）。
///
/// - 日记写 Agent 级记忆（不拼完字符串就丢）；
/// - 主动消息只通过 `message.send` 提交通道请求核心，频率 / 免打扰 / 配额由核心治理（Q97）；
/// - 关系记忆从对话 / 记忆文本提取并写回 Agent 级记忆。
pub struct CompanionPlugin {
  emotion : Emotion
  mut relationship : Relationship
  mut host : &@sidecar.Host?
  mut proactive_enabled : Bool
  mut initialized : Bool
}

///|
pub fn CompanionPlugin::new() -> CompanionPlugin {
  {
    emotion: Emotion::new(),
    relationship: Relationship::new(),
    host: None,
    proactive_enabled: true,
    initialized: false,
  }
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with init(self, config, host) {
  self.host = Some(host)
  self.proactive_enabled = @sidecar.json_bool(config, "proactiveEnabled", default=true)
  self.initialized = true
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with start(self, background, host) {
  let _ = background
  guard self.initialized else {
    raise @sidecar.sidecar_error("陪伴插件在 plugin/init 之前不能 start")
  }
  self.host = Some(host)
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with stop(self) {
  self.host = None
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with health(self) {
  Json::object({
    "status": Json::string("healthy"),
    "initialized": Json::boolean(self.initialized),
    "proactive_enabled": Json::boolean(self.proactive_enabled),
  })
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with manifest(self) {
  build_manifest()
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with tools(self) {
  [
    @sidecar.ToolSpec::new(
      "companion_diary",
      "写当日日记到 Agent 级记忆",
      risk="write",
      parameters=#|{"type":"object","properties":{"date":{"type":"string"},"events":{"type":"array","items":{"type":"string"}}},"required":["date"]},
    ),
    @sidecar.ToolSpec::new(
      "companion_relationship",
      "从对话文本提取关系记忆并写入 Agent 级记忆",
      risk="write",
      parameters=#|{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]},
    ),
    @sidecar.ToolSpec::new(
      "companion_proactive",
      "向核心提交主动消息请求（频率与免打扰由核心治理）",
      risk="write",
      parameters=#|{"type":"object","properties":{"channel":{"type":"string"},"target":{"type":"string"},"content":{"type":"string"},"reason":{"type":"string"},"urgency":{"type":"integer"}},"required":["channel","target","content"]},
    ),
  ]
}

///|
pub impl @sidecar.Plugin for CompanionPlugin with call_tool(self, name, args) {
  let host = match self.host {
    Some(value) => value
    None => raise @sidecar.sidecar_error("陪伴插件未接入宿主")
  }
  match name {
    "companion_diary" => {
      let date = @sidecar.json_string(args, "date")
      let events = @sidecar.json_string_array(args, "events")
      let ok = write_diary(host, date, events)
      Json::object({ "ok": Json::boolean(ok), "date": Json::string(date) })
    }
    "companion_relationship" => {
      let text = @sidecar.json_string(args, "text")
      let extracted = extract_relationship(text)
      self.relationship = merge(self.relationship, extracted)
      let ok = save_relationship(host, self.relationship)
      Json::object({
        "ok": Json::boolean(ok),
        "relationship": self.relationship.to_json(),
      })
    }
    "companion_proactive" => {
      let channel = @sidecar.json_string(args, "channel")
      let target = @sidecar.json_string(args, "target")
      let content = @sidecar.json_string(args, "content")
      let reason = @sidecar.json_string(args, "reason")
      let urgency = @sidecar.json_int(args, "urgency", default=50)
      let request = ProactiveRequest::new(
        if reason != "" { reason } else { "陪伴主动关心" },
        urgency=urgency,
      )
      if !self.proactive_enabled {
        return Json::object({
          "ok": Json::boolean(false),
          "denied": Json::string("插件配置已关闭主动消息"),
        })
      }
      match submit_proactive(host, channel, target, content, request) {
        Ok(response) => response
        Err(message) =>
          Json::object({
            "ok": Json::boolean(false),
            "denied": Json::string(message),
          })
      }
    }
    _ => raise @sidecar.sidecar_error("未知陪伴工具：\{name}")
  }
}

///|
/// 核心事件入口：日记、关系提取与主动消息请求都走宿主通道。
pub impl @sidecar.Plugin for CompanionPlugin with on_event(self, event, data) {
  let host = match self.host {
    Some(value) => value
    None =>
      return Json::object({
        "ok": Json::boolean(false),
        "handled": Json::boolean(false),
      })
  }
  match event {
    "companion.diary" => {
      let date = @sidecar.json_string(data, "date")
      let events = @sidecar.json_string_array(data, "events")
      let ok = write_diary(host, date, events)
      Json::object({
        "ok": Json::boolean(ok),
        "handled": Json::boolean(true),
        "event": Json::string(event),
      })
    }
    "companion.relationship" => {
      let text = @sidecar.json_string(data, "text")
      let extracted = extract_relationship(text)
      self.relationship = merge(self.relationship, extracted)
      let ok = save_relationship(host, self.relationship)
      Json::object({
        "ok": Json::boolean(ok),
        "handled": Json::boolean(true),
        "event": Json::string(event),
      })
    }
    "companion.proactive" => {
      let request = ProactiveRequest::new(
        @sidecar.json_string(data, "reason"),
        urgency=@sidecar.json_int(data, "urgency", default=50),
        quiet_hours=@sidecar.json_bool(data, "quiet_hours"),
      )
      if !self.proactive_enabled {
        return Json::object({
          "ok": Json::boolean(false),
          "handled": Json::boolean(true),
          "denied": Json::string("插件配置已关闭主动消息"),
        })
      }
      match submit_proactive(
        host,
        @sidecar.json_string(data, "channel"),
        @sidecar.json_string(data, "target"),
        @sidecar.json_string(data, "content"),
        request,
      ) {
        Ok(response) =>
          Json::object({
            "ok": Json::boolean(proactive_approved(response)),
            "handled": Json::boolean(true),
            "result": response,
          })
        Err(message) =>
          Json::object({
            "ok": Json::boolean(false),
            "handled": Json::boolean(true),
            "denied": Json::string(message),
          })
      }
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
/// 以 sidecar 方式启动陪伴插件。
pub async fn run_plugin(socket_path : String) -> Unit raise Error {
  @sidecar.run(CompanionPlugin::new(), socket_path)
}
