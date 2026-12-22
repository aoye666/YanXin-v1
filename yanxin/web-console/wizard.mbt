///|
/// 初始化向导（6 步）。
///
/// 设计要点：
/// - **纯函数化**：状态计算与步骤校验都不碰网络，便于单测；
/// - **可重入**：任何一步都可以重复提交，已完成的步骤直接幂等返回；
/// - **完成态落库**：完成标记写 `ui_prefs`（键 `wizard.completed`），
///   这样换浏览器 / 清 cookie 后不会又弹向导；
/// - **不强制**：渠道（channel）与研志包（pack）都可跳过，只要求
///   改密码 → 建 Agent → 写世界模板这三步有实际产物。
///
/// 错误用 `WizardResult::Err` 收敛成值，而不是 `raise`：
/// 各步既要写文件（async）又要返回业务错误，混用 `raise` 会让
/// 错误类型在 `async`/同步边界上对不上（实测 4118）。
pub struct WizardStep {
  id : String
  title : String
  optional : Bool
}

///|
pub fn WizardStep::new(
  id : String,
  title : String,
  optional : Bool,
) -> WizardStep {
  { id, title, optional, }
}

///|
/// 六步定义（顺序即 `step` 序号）。
pub fn wizard_steps() -> Array[WizardStep] {
  [
    WizardStep::new("admin", "设置管理员密码", false),
    WizardStep::new("agent", "创建 Agent", false),
    WizardStep::new("model", "接入模型上游", false),
    WizardStep::new("pack", "安装研志官方包", true),
    WizardStep::new("channel", "接入聊天渠道", true),
    WizardStep::new("world", "初始化世界", false),
    WizardStep::new("complete", "完成", false),
  ]
}

///|
/// `ui_prefs` 里向导完成标记的键名。
pub fn wizard_completed_key() -> String {
  "wizard.completed"
}

///|
/// SQL 字符串转义（单引号翻倍）。
pub fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 读 `ui_prefs` 的一个值；不存在返回 `None`。
pub fn read_pref(db : @storage.Db, key : String) -> String? {
  let sql = "SELECT value FROM ui_prefs WHERE key = '" +
    escape_sql(key) +
    "' LIMIT 1"
  db.query_text(sql) catch {
    _ => None
  }
}

///|
/// 写 `ui_prefs` 的一个值（upsert）。
pub fn write_pref(db : @storage.Db, key : String, value : String) -> Unit {
  let now = @env.now()
  let sql = "INSERT OR REPLACE INTO ui_prefs (key, value, updated_at) VALUES ('" +
    escape_sql(key) +
    "', '" +
    escape_sql(value) +
    "', " +
    now.to_string() +
    ")"
  db.exec(sql) catch {
    _ => ()
  }
}

///|
/// 向导完成态。
pub fn is_wizard_completed(db : @storage.Db) -> Bool {
  match read_pref(db, wizard_completed_key()) {
    Some(value) => value == "1" || value == "true"
    None => false
  }
}

///|
/// 数据目录里的 `world.yml` 路径。
pub fn world_path(data_dir : String) -> String {
  data_dir + "/agents/yanzhi/world.yml"
}

///|
/// 默认世界模板（与 yanzhi 的 `world_template_json` 保持同一形状）。
pub fn default_world() -> Json {
  Json::object({
    "template": Json::string("default"),
    "tick_seconds": Json::number(60.0),
    "places": Json::array([
      Json::object({
        "id": Json::string("home"),
        "name": Json::string("小研的房间"),
        "description": Json::string("一间摆着书桌和软椅的小房间"),
      }),
      Json::object({
        "id": Json::string("garden"),
        "name": Json::string("庭院"),
        "description": Json::string("长着几棵树的小院子"),
      }),
    ]),
  })
}

///|
/// 向导状态快照（供 `GET /api/wizard`）。
pub struct WizardState {
  needs_admin : Bool
  has_agent : Bool
  has_provider : Bool
  has_channel : Bool
  has_pack : Bool
  has_world : Bool
  completed : Bool
  step : Int32
  agents : Array[String]
}

///|
/// 计算当前向导状态。
pub async fn wizard_state(db : @storage.Db, data_dir : String) -> WizardState {
  let admins = count_rows(db, "admin_users")
  let agents = list_ids(db, "SELECT id FROM agents ORDER BY id ASC")
  let channels = count_rows(db, "channel_accounts")
  let providers = list_providers(data_dir)
  let has_provider = providers.length() > 0
  let has_pack = @fs.exists(data_dir + "/agents/yanzhi/AGENTS.md") catch {
    _ => false
  }
  let has_world = @fs.exists(world_path(data_dir)) catch { _ => false }
  let needs_admin = admins == 0
  let has_agent = agents.length() > 0
  let has_channel = channels > 0
  let completed = is_wizard_completed(db)
  // step = 第一个还没完成的步骤序号（1 起）。管理员就位后从 2 开始，
  // 这样首次启动时用户必然先看到「设置管理员密码」。
  let mut step = 1
  if !needs_admin {
    step = 2
  }
  if !needs_admin && has_agent {
    step = 3
  }
  if !needs_admin && has_agent && has_provider {
    step = 4
  }
  if !needs_admin && has_agent && has_provider && has_pack {
    step = 5
  }
  if !needs_admin && has_agent && has_provider && has_pack && has_world {
    step = 6
  }
  if completed {
    step = 7
  }
  {
    needs_admin,
    has_agent,
    has_provider,
    has_channel,
    has_pack,
    has_world,
    completed,
    step,
    agents,
  }
}

///|
pub fn WizardState::to_json(self : WizardState) -> Json {
  let agent_items : Array[Json] = []
  for id in self.agents {
    agent_items.push(Json::string(id))
  }
  let steps : Array[Json] = []
  for item in wizard_steps() {
    steps.push(
      Json::object({
        "id": Json::string(item.id),
        "title": Json::string(item.title),
        "optional": Json::boolean(item.optional),
      }),
    )
  }
  Json::object({
    "needs_admin": Json::boolean(self.needs_admin),
    "has_agent": Json::boolean(self.has_agent),
    "has_provider": Json::boolean(self.has_provider),
    "has_channel": Json::boolean(self.has_channel),
    "has_pack": Json::boolean(self.has_pack),
    "has_world": Json::boolean(self.has_world),
    "completed": Json::boolean(self.completed),
    "step": Json::number(self.step.to_double()),
    "agents": Json::array(agent_items),
    "official_pack": Json::object({
      "id": Json::string("yanzhi"),
      "installed": Json::boolean(self.has_pack),
    }),
    "world_template": Json::object({
      "id": Json::string("default"),
      "applied": Json::boolean(self.has_world),
    }),
    "steps": Json::array(steps),
  })
}

///|
fn count_rows(db : @storage.Db, table : String) -> Int32 {
  let value = db.query_int("SELECT COUNT(*) FROM " + table) catch { _ => None }
  match value {
    Some(number) => number.to_int()
    None => 0
  }
}

///|
fn list_ids(db : @storage.Db, sql : String) -> Array[String] {
  let rows = db.query_rows(sql) catch { _ => [] }
  let out : Array[String] = []
  for row in rows {
    out.push(row.get_text(0))
  }
  out
}

///|
/// 一次分步提交的结果（错误也当值返回，避免 async 边界上的错误类型冲突）。
pub(all) enum WizardResult {
  WizardOk(WizardOutcome)
  WizardErr(String)
}

///|
pub struct WizardOutcome {
  step : String
  message : String
  state : WizardState
}

///|
pub fn WizardOutcome::to_json(self : WizardOutcome) -> Json {
  Json::object({
    "step": Json::string(self.step),
    "message": Json::string(self.message),
    "state": self.state.to_json(),
  })
}

///|
pub fn WizardResult::to_json(self : WizardResult) -> Json {
  match self {
    WizardOk(outcome) => json_ok(outcome.to_json())
    WizardErr(message) => json_error(message)
  }
}

///|
pub fn WizardResult::status(self : WizardResult) -> Int32 {
  match self {
    WizardOk(_) => 200
    WizardErr(_) => 400
  }
}

///|
/// 处理向导分步提交。
///
/// `step` 取值：`admin` / `agent` / `pack` / `channel` / `world` / `complete`。
/// 每步只做自己的事，不改动其他步骤的产物。
pub async fn wizard_submit(
  db : @storage.Db,
  auth : AuthStore,
  data_dir : String,
  step : String,
  body : Json,
) -> WizardResult {
  match step {
    "admin" => {
      let username = body_text(body, "username")
      let password = body_text(body, "password")
      let user = if username == "" { "admin" } else { username }
      guard password != "" else { return WizardErr("密码不能为空") }
      guard password.length() >= 6 else {
        return WizardErr("密码至少 6 位")
      }
      let saved = try {
        auth.set_admin(user, password)
        true
      } catch {
        _ => false
      }
      if !saved {
        return WizardErr("保存管理员失败")
      }
      wizard_done(db, data_dir, "admin", "管理员密码已更新")
    }
    "agent" => {
      let id = body_text(body, "id")
      let name = body_text(body, "name")
      let agent_id = if id == "" { "yanzhi" } else { id }
      let agent_name = if name == "" { "研心" } else { name }
      let created : @agent-engine.Agent? = Some(
        @agent-engine.Agent::create(db, data_dir, agent_id, agent_name),
      ) catch {
        _ => None
      }
      match created {
        Some(agent) =>
          wizard_done(
            db,
            data_dir,
            "agent",
            "已创建 Agent：" + agent.name(),
          )
        None => WizardErr("创建 Agent 失败")
      }
    }
    "model" => {
      // 接入模型上游：写 config.yml 的 llm.providers，并把默认别名指向它，
      // 这样下一步就能直接对话（否则 chat 会报 no_provider）。
      let name = body_text(body, "name")
      let base_url = body_text(body, "base_url")
      let key_ref = body_text(body, "key_ref")
      let models_text = body_text(body, "models")
      let provider_name = if name == "" { "default" } else { name }
      let saved = save_provider(
        data_dir,
        provider_name,
        base_url,
        key_ref,
        models_text,
        api_key=body_text(body, "api_key"),
        protocol=body_text(body, "protocol"),
      )
      match saved {
        ConfigOk(_) => {
          append_log(
            data_dir,
            "info",
            "wizard",
            "已接入上游：" + provider_name,
          ) catch {
            _ => ()
          }
          wizard_done(
            db,
            data_dir,
            "model",
            "已接入上游：" + provider_name,
          )
        }
        ConfigErr(message) => WizardErr(message)
      }
    }
    "pack" => {
      let dir = data_dir + "/agents/yanzhi"
      let made = try {
        @fs.mkdir(dir, recursive=true, allow_exist=true)
        true
      } catch {
        _ => false
      }
      if !made {
        return WizardErr("创建研志目录失败")
      }
      for file in ["AGENTS.md", "SOUL.md", "USER.md"] {
        let path = dir + "/" + file
        let exists = @fs.exists(path) catch { _ => false }
        if !exists {
          let written = try {
            @fs.write_file(
              path,
              @utf8.encode(""),
              append=false,
              create_mode=@fs.CreateMode::CreateNew,
              permission=384,
            )
            true
          } catch {
            _ => false
          }
          if !written {
            return WizardErr("写入研志文件失败：" + file)
          }
        }
      }
      let plugins = install_official_plugins(data_dir)
      append_log(
        data_dir,
        "info",
        "wizard",
        "已登记研志插件：" + plugins.to_string() + " 个",
      )
      wizard_done(
        db,
        data_dir,
        "pack",
        "研志官方包已安装（插件 " + plugins.to_string() + " 个）",
      )
    }
    "channel" => {
      let id = body_text(body, "id")
      let protocol = body_text(body, "protocol")
      let agent = body_text(body, "agent")
      if id == "" || protocol == "" || agent == "" {
        // 空提交 = 跳过，不算错误
        return wizard_done(db, data_dir, "channel", "已跳过渠道接入")
      }
      let now = @env.now()
      let sql = "INSERT OR REPLACE INTO channel_accounts" +
        " (id, protocol, endpoint, key_ref, agent, enabled, created_at, updated_at)" +
        " VALUES ('" +
        escape_sql(id) +
        "', '" +
        escape_sql(protocol) +
        "', '" +
        escape_sql(body_text(body, "endpoint")) +
        "', '" +
        escape_sql(body_text(body, "key_ref")) +
        "', '" +
        escape_sql(agent) +
        "', 1, " +
        now.to_string() +
        ", " +
        now.to_string() +
        ")"
      db.exec(sql) catch {
        _ => ()
      }
      wizard_done(db, data_dir, "channel", "渠道已保存")
    }
    "world" => {
      let dir = data_dir + "/agents/yanzhi"
      let made = try {
        @fs.mkdir(dir, recursive=true, allow_exist=true)
        true
      } catch {
        _ => false
      }
      if !made {
        return WizardErr("创建世界目录失败")
      }
      let written = try {
        @fs.write_file(
          world_path(data_dir),
          @utf8.encode(default_world().stringify()),
          append=false,
          create_mode=@fs.CreateMode::OpenOrCreate,
        )
        true
      } catch {
        _ => false
      }
      if !written {
        return WizardErr("写入 world.yml 失败")
      }
      wizard_done(db, data_dir, "world", "世界模板已应用")
    }
    "complete" => {
      let state = wizard_state(db, data_dir)
      guard !state.needs_admin else {
        return WizardErr("请先设置管理员密码")
      }
      guard state.has_agent else { return WizardErr("请先创建 Agent") }
      write_pref(db, wizard_completed_key(), "1")
      wizard_done(db, data_dir, "complete", "初始化完成")
    }
    _ => WizardErr("未知步骤：" + step)
  }
}

///|
/// 统一收尾：重新算状态、拼结果。
async fn wizard_done(
  db : @storage.Db,
  data_dir : String,
  step : String,
  message : String,
) -> WizardResult {
  let state = wizard_state(db, data_dir)
  WizardOk({ step, message, state, })
}

///|
fn body_text(body : Json, key : String) -> String {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}
