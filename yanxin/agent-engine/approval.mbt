///|
/// 审批模式（对应 `/normal` `/plan` `/approval` `/deny` 四个命令）。
///
/// - `Normal`：直接执行，不需要额外确认。
/// - `Plan`：先给出计划（只读），等用户批准后才执行写操作。
/// - `Approval`：每个危险操作前二次确认。
/// - `Deny`：拒绝一切写操作（只读模式）。
pub(all) enum ApprovalMode {
  Normal
  Plan
  Approval
  Deny
}

///|
pub fn ApprovalMode::to_string(self : ApprovalMode) -> String {
  match self {
    Normal => "normal"
    Plan => "plan"
    Approval => "approval"
    Deny => "deny"
  }
}

///|
pub fn ApprovalMode::from_string(
  value : String,
) -> ApprovalMode raise ApprovalError {
  match value {
    "normal" => Normal
    "plan" => Plan
    "approval" => Approval
    "deny" => Deny
    _ => raise approval_error("未知审批模式：\{value}")
  }
}

///|
/// 审批错误。
pub(all) suberror ApprovalError {
  ApprovalError(message~ : String)
}

///|
fn approval_error(message : String) -> ApprovalError {
  ApprovalError::ApprovalError(message~)
}

///|
/// 一次操作的危险等级。
pub(all) enum Risk {
  /// 纯读（文件读、搜索、记忆读）。
  Read
  /// 写（文件写、shell）。
  Write
  /// 危险（删除、提权、网络外发）。
  Dangerous
}

///|
pub fn Risk::to_string(self : Risk) -> String {
  match self {
    Read => "read"
    Write => "write"
    Dangerous => "dangerous"
  }
}

///|
/// 审批判定结果。
pub(all) enum Decision {
  /// 放行。
  Allow
  /// 需要用户确认（返回待确认的操作描述）。
  NeedsApproval(String)
  /// 拒绝。
  Deny(String)
}

///|
/// 审批门：**纯判定**，不执行操作。
///
/// 判定规则：
///
/// | 模式 \ 风险 | Read | Write | Dangerous |
/// | --- | --- | --- | --- |
/// | normal | allow | allow | needs-approval |
/// | plan | allow | needs-approval（先给计划） | needs-approval |
/// | approval | allow | needs-approval | needs-approval |
/// | deny | allow | deny | deny |
pub struct ApprovalGate {
  mode : ApprovalMode
  /// 用户显式授信：跳过全部风险判定（控制台「允许危险工具」开关用）。
  trusted : Bool
}

///|
pub fn ApprovalGate::new(mode : ApprovalMode) -> ApprovalGate {
  { mode, trusted: false, }
}

///|
/// 授信放行：保留模式信息，但所有操作都 `Allow`。
///
/// 只在"用户本人在场、且显式勾选过"的入口用（控制台对话页）；
/// CLI、定时任务这类无人值守场景不要开。
pub fn ApprovalGate::trust_all(self : ApprovalGate) -> ApprovalGate {
  { mode: self.mode, trusted: true, }
}

///|
pub fn ApprovalGate::is_trusted(self : ApprovalGate) -> Bool {
  self.trusted
}

///|
pub fn ApprovalGate::mode(self : ApprovalGate) -> ApprovalMode {
  self.mode
}

///|
pub fn ApprovalGate::decide(
  self : ApprovalGate,
  risk : Risk,
  operation : String,
) -> Decision {
  if self.trusted {
    Allow
  } else {
    match self.mode {
      Normal =>
        match risk {
          Read | Write => Allow
          Dangerous => NeedsApproval(operation)
        }
      Plan =>
        match risk {
          Read => Allow
          Write | Dangerous => NeedsApproval("计划待批准：" + operation)
        }
      Approval =>
        match risk {
          Read => Allow
          Write | Dangerous => NeedsApproval(operation)
        }
      Deny =>
        match risk {
          Read => Allow
          Write =>
            Deny(
              "当前是只读模式（/deny），拒绝写操作：" +
              operation,
            )
          Dangerous =>
            Deny(
              "当前是只读模式（/deny），拒绝危险操作：" +
              operation,
            )
        }
    }
  }
}

///|
/// 解析 `/normal` `/plan` `/approval` `/deny` 命令；不是命令返回 `None`。
pub fn parse_command(input : String) -> ApprovalMode? {
  let trimmed = input.trim()
  match trimmed {
    "/normal" => Some(Normal)
    "/plan" => Some(Plan)
    "/approval" => Some(Approval)
    "/deny" => Some(Deny)
    _ => None
  }
}
