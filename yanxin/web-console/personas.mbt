///|
/// Agent / 人格的 Web 管理：新建、重命名、删除、人格文件读写。
///
/// 约定（SPEC-web-console）：配置模式里改 Agent 人格文件即时生效；
/// REST 提供 Agent CRUD / 人格文件读写。人格目录自包含于
/// `data_dir/agents/<id>/`，读写都带路径围栏，只允许人格白名单文件。

///|
/// 允许在 Web 端读写的人格文件白名单。
let persona_whitelist : Array[String] = [
  "AGENTS.md", "SOUL.md", "USER.md", "boot.md",
]

///|
fn persona_allowed(file : String) -> Bool {
  for name in persona_whitelist {
    if name == file {
      return true
    }
  }
  false
}

///|
/// id 必须是不含路径分隔 / 越界的单段名（人格目录按 id 拼）。
fn valid_agent_id(id : String) -> Bool {
  id != "" &&
  !id.contains("/") &&
  !id.contains("\\") &&
  !id.contains("..") &&
  !id.contains("\u{0}")
}

///|
/// 新建 Agent：复用 agent-engine 的 create（建人格目录 + 三件套 + 写库）。
pub async fn create_agent(
  app : ConsoleApp,
  id : String,
  name : String,
) -> ConfigResult {
  guard valid_agent_id(id) else { return ConfigErr("非法 Agent ID") }
  guard name != "" else { return ConfigErr("名称不能为空") }
  let agent = @agent-engine.Agent::create(app.db, app.data_dir, id, name) catch {
    @agent-engine.AgentError::AgentError(message~) => return ConfigErr(message)
    _ => return ConfigErr("创建 Agent 失败")
  }
  ConfigOk(Json::object({ "id": Json::string(agent.id()) }))
}

///|
/// 重命名 Agent。
pub async fn rename_agent(
  app : ConsoleApp,
  id : String,
  name : String,
) -> ConfigResult {
  guard name != "" else { return ConfigErr("名称不能为空") }
  let found = @agent-engine.Agent::find(app.db, id) catch { _ => None }
  guard found is Some(_) else { return ConfigErr("Agent 不存在：\{id}") }
  app.db.exec(
    "UPDATE agents SET name = '" +
    escape_sql(name) +
    "', updated_at = " +
    @env.now().to_string() +
    " WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => return ConfigErr("重命名失败")
  }
  ConfigOk(Json::object({ "id": Json::string(id) }))
}

///|
/// 删除 Agent：删库行 + 递归删人格目录。
pub async fn delete_agent(app : ConsoleApp, id : String) -> ConfigResult {
  let found = @agent-engine.Agent::find(app.db, id) catch { _ => None }
  let agent = match found {
    Some(value) => value
    None => return ConfigErr("Agent 不存在：\{id}")
  }
  app.db.exec("DELETE FROM agents WHERE id = '" + escape_sql(id) + "'") catch {
    _ => return ConfigErr("删除失败")
  }
  @fs.rmdir(agent.persona_dir(), recursive=true) catch {
    _ => ()
  }
  ConfigOk(Json::object({ "id": Json::string(id) }))
}

///|
/// 读人格文件内容（缺失返回空串）。
pub async fn read_persona(
  app : ConsoleApp,
  id : String,
  file : String,
) -> ConfigResult {
  guard persona_allowed(file) else {
    return ConfigErr("不允许的人格文件：\{file}")
  }
  let found = @agent-engine.Agent::find(app.db, id) catch { _ => None }
  let agent = match found {
    Some(value) => value
    None => return ConfigErr("Agent 不存在：\{id}")
  }
  let text = agent.persona_text(file) catch { _ => "" }
  ConfigOk(Json::string(text))
}

///|
/// 写人格文件（路径围栏 + 白名单），保存即生效（下一轮对话读取）。
pub async fn write_persona(
  app : ConsoleApp,
  id : String,
  file : String,
  content : String,
) -> ConfigResult {
  guard persona_allowed(file) else {
    return ConfigErr("不允许的人格文件：\{file}")
  }
  let found = @agent-engine.Agent::find(app.db, id) catch { _ => None }
  let agent = match found {
    Some(value) => value
    None => return ConfigErr("Agent 不存在：\{id}")
  }
  let resolved = resolve_workspace_path(agent.persona_dir(), file) catch {
    ConsoleError::ConsoleError(message~) => return ConfigErr(message)
    _ => return ConfigErr("路径越界")
  }
  @fs.write_file(
    resolved,
    @utf8.encode(content),
    append=false,
    create_mode=@fs.CreateMode::OpenOrCreate,
    permission=384,
  ) catch {
    _ => return ConfigErr("写入人格文件失败")
  }
  app.db.exec(
    "UPDATE agents SET updated_at = " +
    @env.now().to_string() +
    " WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    _ => ()
  }
  ConfigOk(Json::object({ "file": Json::string(file) }))
}

///|
/// ConfigResult → HTTP API 结果（成功 200 / 业务错误 400）。
pub fn config_api_result(outcome : ConfigResult) -> ApiResult {
  match outcome {
    ConfigOk(data) => ApiResult::new(200, json_ok(data))
    ConfigErr(message) => ApiResult::new(400, json_error(message))
  }
}
