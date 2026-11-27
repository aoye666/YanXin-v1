///|
/// Agent 模型错误。
pub(all) suberror AgentError {
  AgentError(message~ : String)
}

///|
fn agent_error(message : String) -> AgentError {
  AgentError::AgentError(message~)
}

///|
/// 人格三件套（初始化时创建空模板，用户可编辑）。
let persona_files : Array[String] = ["AGENTS.md", "SOUL.md", "USER.md"]

///|
/// 一个 Agent 定义：人格目录 + 名称。
///
/// 目录自包含（`data_dir/agents/<id>/`），整包可迁移。
pub struct Agent {
  id : String
  name : String
  persona_dir : String
}

///|
pub fn Agent::id(self : Agent) -> String {
  self.id
}

///|
pub fn Agent::name(self : Agent) -> String {
  self.name
}

///|
pub fn Agent::persona_dir(self : Agent) -> String {
  self.persona_dir
}

///|
/// 按 id 查 Agent；不存在返回 `None`。
pub fn Agent::find(db : @storage.Db, id : String) -> Agent? raise AgentError {
  let sql = "SELECT id, name, persona_dir FROM agents WHERE id = '" +
    escape_sql(id) +
    "' LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise agent_error("查询 Agent 失败：\{message}")
    _ => raise agent_error("查询 Agent 失败")
  }
  match row {
    Some(value) =>
      Some({
        id: value.get_text(0),
        name: value.get_text(1),
        persona_dir: value.get_text(2),
      })
    None => None
  }
}

///|
/// 创建 Agent：建人格目录 + 三件套空模板，并写库。
///
/// 幂等：库里已有该 id 则直接返回；文件已存在则跳过。
pub async fn Agent::create(
  db : @storage.Db,
  data_dir : String,
  id : String,
  name : String,
) -> Agent raise AgentError {
  match Agent::find(db, id) {
    Some(agent) => return agent
    None => ()
  }
  let persona_dir = data_dir + "/agents/" + id
  @fs.mkdir(persona_dir, recursive=true, allow_exist=true) catch {
    _ => raise agent_error("创建 Agent 目录失败：\{persona_dir}")
  }
  for file in persona_files {
    let path = persona_dir + "/" + file
    let exists = @fs.exists(path) catch { _ => false }
    if !exists {
      @fs.write_file(
        path,
        @utf8.encode(""),
        append=false,
        create_mode=@fs.CreateMode::CreateNew,
        permission=384,
      ) catch {
        _ => raise agent_error("创建人格文件失败：\{path}")
      }
    }
  }
  let now = @env.now()
  let sql = "INSERT INTO agents (id, name, persona_dir, created_at, updated_at)" +
    " VALUES ('" +
    escape_sql(id) +
    "', '" +
    escape_sql(name) +
    "', '" +
    escape_sql(persona_dir) +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ")"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise agent_error("写入 Agent 失败：\{message}")
    _ => raise agent_error("写入 Agent 失败")
  }
  { id, name, persona_dir, }
}

///|
/// 读取人格文件内容；缺失返回空串（便于「未配置」时降级）。
pub async fn Agent::persona_text(self : Agent, file : String) -> String {
  let path = self.persona_dir + "/" + file
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return ""
  }
  let data = @fs.read_file(path) catch { _ => return "" }
  data.text()
}
