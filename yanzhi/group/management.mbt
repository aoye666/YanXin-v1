///|
/// 群管动作种类：禁言 / 踢人 / 公告。
#derive(Eq)
pub enum ManagementActionKind {
  Mute
  Kick
  Announce
}

///|
/// 群管动作意图（从群管指令解析后的结构化表达）。
pub struct ManagementAction {
  kind : ManagementActionKind
  group_id : String
  target_user_id : String
  reason : String
  duration_seconds : Int32
}

///|
pub fn ManagementAction::new(
  kind : ManagementActionKind,
  group_id : String,
  target_user_id~ : String = "",
  reason~ : String = "",
  duration_seconds~ : Int32 = 0,
) -> ManagementAction {
  { kind, group_id, target_user_id, reason, duration_seconds, }
}

///|
/// 禁言动作（枚举变体跨包不可直接构造，这里给显式构造器）。
pub fn ManagementAction::mute(
  group_id : String,
  target_user_id : String,
  reason~ : String = "",
  duration_seconds~ : Int32 = 0,
) -> ManagementAction {
  ManagementAction::new(
    Mute,
    group_id,
    target_user_id~,
    reason~,
    duration_seconds~,
  )
}

///|
pub fn ManagementAction::kick(
  group_id : String,
  target_user_id : String,
  reason~ : String = "",
) -> ManagementAction {
  ManagementAction::new(Kick, group_id, target_user_id~, reason~)
}

///|
pub fn ManagementAction::announce(
  group_id : String,
  reason~ : String = "",
) -> ManagementAction {
  ManagementAction::new(Announce, group_id, reason~)
}

///|
/// 操作者 / 目标的角色。
#derive(Eq)
pub enum OperatorRole {
  Owner
  Admin
  Member
}

///|
pub fn OperatorRole::owner() -> OperatorRole {
  Owner
}

///|
pub fn OperatorRole::admin() -> OperatorRole {
  Admin
}

///|
pub fn OperatorRole::member() -> OperatorRole {
  Member
}

///|
/// 权限判定上下文。
pub struct ManagementContext {
  operator_id : String
  operator_role : OperatorRole
  target_user_id : String
  target_role : OperatorRole
  require_approval : Bool
}

///|
pub fn ManagementContext::new(
  operator_id : String,
  operator_role : OperatorRole,
  target_user_id~ : String = "",
  target_role~ : OperatorRole = Member,
  require_approval~ : Bool = false,
) -> ManagementContext {
  { operator_id, operator_role, target_user_id, target_role, require_approval, }
}

///|
/// 审批结果：无需审批 / 需要审批 / 已拒绝。
pub enum Approval {
  NotRequired
  Required
  Denied
}

///|
/// 结构化群管意图：`allowed` 表示是否放行，`approval` 表示是否需要人工审批。
pub struct ManagementIntent {
  action : ManagementAction
  allowed : Bool
  approval : Approval
  reason : String
}

///|
/// 群管动作权限判定。
///
/// 规则：
/// - 禁言 / 公告：需要管理员以上（Owner / Admin）；
/// - 踢人：只有群主（Owner）可以；
/// - 不能对自己 / 群主执行动作，管理员不能动管理员；
/// - 禁言 / 踢人必须有目标用户；
/// - `require_approval=true` 时，即使权限放行也返回 `Required`。
pub fn plan_management_action(
  action : ManagementAction,
  ctx : ManagementContext,
) -> ManagementIntent {
  let mut reason = ""
  let mut allowed = true
  if ctx.operator_role == Member {
    allowed = false
    reason = "只有管理员以上可以执行群管动作"
  } else if action.kind == Kick && ctx.operator_role != Owner {
    allowed = false
    reason = "踢人需要群主权限"
  }
  if allowed && action.kind != Announce {
    if action.target_user_id == "" {
      allowed = false
      reason = "禁言 / 踢人缺少目标用户"
    } else if action.target_user_id == ctx.operator_id {
      allowed = false
      reason = "不能对自己执行群管动作"
    } else if ctx.target_user_id == action.target_user_id {
      if ctx.target_role == Owner {
        allowed = false
        reason = "不能对群主执行群管动作"
      } else if ctx.target_role == Admin && ctx.operator_role != Owner {
        allowed = false
        reason = "不能对管理员执行群管动作"
      }
    }
  }
  let approval = if !allowed {
    Denied
  } else if ctx.require_approval {
    Required
  } else {
    NotRequired
  }
  { action, allowed, approval, reason, }
}
