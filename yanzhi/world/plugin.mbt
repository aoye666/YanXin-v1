///|
/// 世界工具的参数 schema（JSON Schema 文本，交给核心当工具注册元数据）。
let world_status_parameters : String =
  #|{"type":"object","properties":{},"additionalProperties":false}

///|
let world_look_parameters : String =
  #|{"type":"object","properties":{"entity":{"type":"string","description":"实体或地点；省略则看世界概览"}},"additionalProperties":false}

///|
let world_act_parameters : String =
  #|{"type":"object","properties":{"action":{"type":"string"},"target":{"type":"string"}},"required":["action"],"additionalProperties":false}

///|
let world_say_parameters : String =
  #|{"type":"object","properties":{"content":{"type":"string"}},"required":["content"],"additionalProperties":false}

///|
/// 世界工具：名字按 SPEC-yanzhi-plugins 的要求是
/// `world_status` / `world_look` / `world_act` / `world_say`。
///
/// 工具元数据由 sidecar 在 `plugin/init` 响应与 `tool/list` 里交给核心，
/// 核心再按 `plugin.<plugin_id>.<tool>` 注册成统一工具。
pub fn tool_specs() -> Array[@sidecar.ToolSpec] {
  [
    @sidecar.ToolSpec::new(
      "world_status",
      "查看当前世界状态（tick、时间、实体 / 地点数量）",
      risk="read",
      parameters=world_status_parameters,
    ),
    @sidecar.ToolSpec::new(
      "world_look",
      "看一个实体或地点；省略 entity 时返回世界概览",
      risk="read",
      parameters=world_look_parameters,
    ),
    @sidecar.ToolSpec::new(
      "world_act",
      "在世界里提交一次行动",
      risk="write",
      parameters=world_act_parameters,
    ),
    @sidecar.ToolSpec::new(
      "world_say",
      "在世界里发言（写入 World 记忆桶）",
      risk="write",
      parameters=world_say_parameters,
    ),
  ]
}

///|
/// 解析 `HH:MM` 为 (时, 分)。
fn parse_clock(text : String) -> (Int32, Int32)? {
  let parts = text.split(":").collect()
  if parts.length() != 2 {
    return None
  }
  let hour = @string.parse_int(parts[0]) catch {
    _ => return None
  }
  let minute = @string.parse_int(parts[1]) catch {
    _ => return None
  }
  if hour < 0 || hour > 24 || minute < 0 || minute > 59 {
    return None
  }
  Some((hour, minute))
}

///|
/// 从配置里取活动窗口：顶层 `windowStart` / `windowEnd`（HH:MM），
/// 也兼容 `window: {start, end}` 对象；没配或配错都是全天（`None`）。
fn window_from_config(config : Json) -> TickWindow? {
  let mut start = @sidecar.json_string(config, "windowStart")
  let mut finish = @sidecar.json_string(config, "windowEnd")
  match @sidecar.json_field(config, "window") {
    Object(map) => {
      if start == "" {
        match map.get("start") {
          Some(String(text)) => start = text
          _ => ()
        }
      }
      if finish == "" {
        match map.get("end") {
          Some(String(text)) => finish = text
          _ => ()
        }
      }
    }
    _ => ()
  }
  let parsed_start = parse_clock(start)
  let parsed_finish = parse_clock(finish)
  match (parsed_start, parsed_finish) {
    (Some(a), Some(b)) => Some(TickWindow::new(a.0, a.1, b.0, b.1))
    _ => None
  }
}

///|
/// 看实体 / 地点时的目标名：工具参数里 `entity` 优先，也认 `target` / `place`。
fn look_target(args : Json) -> String {
  for key in ["entity", "target", "place", "name"] {
    let value = @sidecar.json_string(args, key)
    if value != "" {
      return value
    }
  }
  ""
}

///|
/// 世界插件的 sidecar 实现。
///
/// - `plugin/init`：读配置与插件存储里上次的快照；
/// - `plugin/start`：起本地拍（`tick_loop`），**不走**核心的 `event/dispatch`；
/// - 世界事件写 memory 的 World 桶，写失败留在 pending 里下一拍重试；
/// - 世界状态按拍落插件存储，重启后接着上次的 tick。
pub struct WorldPlugin {
  mut state : WorldState
  mut pending : Array[Json]
  mut host : &@sidecar.Host?
  mut world_id : String
  mut tick_ms : Double
  mut window : TickWindow?
  mut initialized : Bool
  mut started : Bool
  mut dirty : Bool
}

///|
pub fn WorldPlugin::new() -> WorldPlugin {
  {
    state: default_world(),
    pending: [],
    host: None,
    world_id: "default",
    tick_ms: 60_000.0,
    window: None,
    initialized: false,
    started: false,
    dirty: false,
  }
}

///|
/// 把最后一个世界事件放进待写记忆队列（`act_json` / `say_json` 各 push 一条）。
fn WorldPlugin::enqueue_last_event(self : WorldPlugin) -> Unit {
  let events = self.state.events()
  if events.length() > 0 {
    self.pending.push(events[events.length() - 1])
    self.dirty = true
  }
}

///|
/// 刷 pending：能写的写进 memory；被拒 / 超时的留在队列里，下一拍再试。
/// 然后按需把世界状态与 pending 一起落插件存储。
async fn WorldPlugin::flush(
  self : WorldPlugin,
  host : &@sidecar.Host,
) -> Unit noraise {
  if self.pending.length() > 0 {
    let remaining : Array[Json] = []
    let mut blocked = false
    for event in self.pending {
      if blocked {
        remaining.push(event)
      } else if write_event(host, self.world_id, event) {
        self.dirty = true
      } else {
        blocked = true
        remaining.push(event)
      }
    }
    self.pending = remaining
  }
  if self.dirty || self.pending.length() > 0 {
    if save_snapshot(host, self.state, self.pending) {
      self.dirty = false
    }
  }
}

///|
/// 用已保存的 host 刷一次（工具调用后立刻写记忆，不等下一拍）。
async fn WorldPlugin::flush_now(self : WorldPlugin) -> Unit noraise {
  match self.host {
    Some(host) => self.flush(host)
    None => ()
  }
}

///|
/// 一拍：按真实时间推进（`advance` 幂等），然后刷 pending / 落盘。
async fn WorldPlugin::handle_tick(
  self : WorldPlugin,
  now_ms : Double,
  host : &@sidecar.Host,
) -> Unit noraise {
  let advanced = advance(
    self.state,
    now_ms,
    window=self.window,
    tick_ms=self.tick_ms,
  )
  if advanced > 0 {
    self.dirty = true
    let _ = host.log(
      "debug",
      "世界推进 \{advanced} 拍（tick=\{self.state.tick}）",
    ) catch {
      _ => ()
    }
  }
  self.flush(host)
}

///|
/// 世界插件的 `plugin/init`：读配置 + 插件存储里的上次快照。
pub impl @sidecar.Plugin for WorldPlugin with init(self, config, host) {
  self.host = Some(host)
  let id = @sidecar.json_string(config, "worldId")
  if id != "" {
    self.world_id = id
  }
  let tick_seconds = @sidecar.json_int(config, "tickSeconds", default=60)
  self.tick_ms = if tick_seconds < 1 {
    60_000.0
  } else {
    tick_seconds.to_double() * 1_000.0
  }
  self.window = window_from_config(config)
  let mut restored = false
  match load_snapshot(host) {
    Some(value) =>
      match restore_snapshot(value) {
        Some((state, pending)) => {
          self.state = state
          self.pending = pending
          restored = true
        }
        None => ()
      }
    None => ()
  }
  if !restored {
    let world_value = @sidecar.json_field(config, "world")
    let from_config = match world_value {
      Object(_) =>
        parse_world(world_value) catch {
          _ => default_world()
        }
      _ => default_world()
    }
    self.state = from_config
  }
  self.initialized = true
}

///|
/// 起本地拍（插件自己的时钟，不走核心 event/dispatch）。
pub impl @sidecar.Plugin for WorldPlugin with start(self, background, host) {
  guard self.initialized else {
    raise @sidecar.sidecar_error("世界插件在 plugin/init 之前不能 start")
  }
  guard !self.started else {
    raise @sidecar.sidecar_error("世界插件重复 plugin/start")
  }
  self.host = Some(host)
  self.started = true
  background.spawn(async fn() {
    tick_loop(self.tick_ms, async fn(now_ms) noraise {
      self.handle_tick(now_ms, host)
    })
  })
}

///|
pub impl @sidecar.Plugin for WorldPlugin with stop(self) {
  match self.host {
    Some(host) => self.flush(host)
    None => ()
  }
  self.started = false
}

///|
pub impl @sidecar.Plugin for WorldPlugin with health(self) {
  Json::object({
    "status": Json::string("healthy"),
    "tick": Json::number(self.state.tick.to_double()),
    "time_ms": Json::number(self.state.time_ms),
    "pending": Json::number(self.pending.length().to_double()),
    "started": Json::boolean(self.started),
    "window": Json::boolean(self.window is Some(_)),
  })
}

///|
pub impl @sidecar.Plugin for WorldPlugin with manifest(self) {
  build_manifest()
}

///|
pub impl @sidecar.Plugin for WorldPlugin with tools(self) {
  tool_specs()
}

///|
pub impl @sidecar.Plugin for WorldPlugin with call_tool(self, name, args) {
  match name {
    "world_status" => status_json(self.state)
    "world_look" => {
      let target = look_target(args)
      if target == "" {
        page_data(self.state)
      } else {
        look_json(self.state, target) catch {
          WorldError::WorldError(message~) =>
            raise @sidecar.sidecar_error(message)
        }
      }
    }
    "world_act" => {
      let action = @sidecar.json_string(args, "action")
      let target = @sidecar.json_string(args, "target")
      let result = act_json(self.state, action, target~) catch {
        WorldError::WorldError(message~) => raise @sidecar.sidecar_error(message)
      }
      self.enqueue_last_event()
      self.flush_now()
      result
    }
    "world_say" => {
      let content = @sidecar.json_string(args, "content")
      let result = say_json(self.state, content) catch {
        WorldError::WorldError(message~) => raise @sidecar.sidecar_error(message)
      }
      self.enqueue_last_event()
      self.flush_now()
      result
    }
    _ => raise @sidecar.sidecar_error("未知世界工具：\{name}")
  }
}

///|
/// 世界工具不收核心主动事件：tick 由插件本地拍驱动，不靠 `event/dispatch`。
pub impl @sidecar.Plugin for WorldPlugin with on_event(self, event, data) {
  let _ = data
  Json::object({
    "ok": Json::boolean(true),
    "handled": Json::boolean(false),
    "event": Json::string(event),
  })
}

///|
/// 以 sidecar 方式启动世界插件（监听 `socket_path`）。
pub async fn run_plugin(socket_path : String) -> Unit raise Error {
  @sidecar.run(WorldPlugin::new(), socket_path)
}
