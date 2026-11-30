///|
/// 模式类型（四内置模板）。
pub(all) enum ModeKind {
  Companion
  Work
  Group
  World
}

///|
pub fn ModeKind::to_string(self : ModeKind) -> String {
  match self {
    Companion => "companion"
    Work => "work"
    Group => "group"
    World => "world"
  }
}

///|
pub fn ModeKind::from_string(value : String) -> ModeKind raise ModeError {
  match value {
    "companion" => Companion
    "work" => Work
    "group" => Group
    "world" => World
    _ => raise mode_error("未知模式：\{value}")
  }
}

///|
/// 模式错误。
pub(all) suberror ModeError {
  ModeError(message~ : String)
}

///|
fn mode_error(message : String) -> ModeError {
  ModeError::ModeError(message~)
}

///|
/// 工具权限：模式能开到多大。
pub(all) enum ToolPermission {
  /// 只读：文件读、搜索、记忆读。
  ReadOnly
  /// 读写：文件写、shell（不含需要二次确认的危险操作）。
  ReadWrite
  /// 全部：含危险操作，必须过审批门。
  Full
}

///|
pub fn ToolPermission::to_string(self : ToolPermission) -> String {
  match self {
    ReadOnly => "read-only"
    ReadWrite => "read-write"
    Full => "full"
  }
}

///|
/// 记忆可见性：模式能看到哪些记忆桶。
pub(all) enum MemoryVisibility {
  /// 只能看本会话。
  SessionOnly
  /// 能看 Agent 级统一记忆（私聊 / 世界共享）。
  AgentLevel
  /// 全部（含群记忆）。
  All
}

///|
pub fn MemoryVisibility::to_string(self : MemoryVisibility) -> String {
  match self {
    SessionOnly => "session-only"
    AgentLevel => "agent-level"
    All => "all"
  }
}

///|
/// 一个模式 = 人格基底 + 行为提示 + 工具权限 + 记忆可见性 + 触发策略。
///
/// 模式**不是独立 Agent**：同一 Agent 下的多个模式共享人格与 Agent 级记忆，
/// 只裁剪行为与能力边界。
pub struct Mode {
  kind : ModeKind
  name : String
  prompt : String
  permission : ToolPermission
  memory : MemoryVisibility
  trigger : String
}

///|
pub fn Mode::kind(self : Mode) -> ModeKind {
  self.kind
}

///|
pub fn Mode::name(self : Mode) -> String {
  self.name
}

///|
pub fn Mode::prompt(self : Mode) -> String {
  self.prompt
}

///|
pub fn Mode::permission(self : Mode) -> ToolPermission {
  self.permission
}

///|
pub fn Mode::memory(self : Mode) -> MemoryVisibility {
  self.memory
}

///|
pub fn Mode::trigger(self : Mode) -> String {
  self.trigger
}

///|
/// 四内置模板。
///
/// | 模式 | 权限 | 记忆 | 触发 |
/// | --- | --- | --- | --- |
/// | companion | read-write | agent-level | 每条消息 |
/// | work | read-write | agent-level | 每条消息 |
/// | group | read-only | all（群记忆） | 被 @ 或命中关键词 |
/// | world | read-only | agent-level | 世界事件驱动 |
pub fn Mode::builtin(kind : ModeKind) -> Mode {
  match kind {
    Companion =>
      {
        kind,
        name: "陪伴",
        prompt: "你在陪伴模式下。像长期相处的朋友一样自然，记得对方说过的事；" +
        "一次 1~3 句，不要清单式回答。",
        permission: ReadWrite,
        memory: AgentLevel,
        trigger: "always",
      }
    Work =>
      {
        kind,
        name: "工作",
        prompt: "你在工作模式下。以完成任务为目标：拆解、执行、验证、汇报结果；" +
        "危险操作先给计划等批准。",
        permission: ReadWrite,
        memory: AgentLevel,
        trigger: "always",
      }
    Group =>
      {
        kind,
        name: "群聊",
        prompt: "你在群聊模式下。群里提到你不等于在叫你；只在被 @ 或话题明显相关时说话。" +
        "不要把私聊内容带进群。",
        permission: ReadOnly,
        memory: All,
        trigger: "mention-or-keyword",
      }
    World =>
      {
        kind,
        name: "世界",
        prompt: "你在世界模式下。世界按真实时间推进；你按自己的作息行动，" +
        "不直接接收用户消息。",
        permission: ReadOnly,
        memory: AgentLevel,
        trigger: "world-event",
      }
  }
}

///|
/// 列出全部内置模式（用于配置页与 doctor）。
pub fn builtin_modes() -> Array[Mode] {
  [
    Mode::builtin(Companion),
    Mode::builtin(Work),
    Mode::builtin(Group),
    Mode::builtin(World),
  ]
}

///|
/// 按名称取内置模式。
pub fn builtin_mode(name : String) -> Mode raise ModeError {
  let kind = ModeKind::from_string(name)
  Mode::builtin(kind)
}
