///|
/// 控制台的写操作（上游 / 任务 / 文件）。
///
/// 统一用 `ActionOutcome` 把错误收敛成值：这些 handler 既要查库又要读文件
/// （都是 async + 各自错误类型），直接 `raise` 会在 async 边界上撞类型。
pub(all) enum ActionOutcome {
  ActionOk(Json)
  ActionErr(String)
}

///|
pub fn ActionOutcome::to_json(self : ActionOutcome) -> Json {
  match self {
    ActionOk(data) => json_ok(data)
    ActionErr(message) => json_error(message)
  }
}

///|
pub fn ActionOutcome::status(self : ActionOutcome) -> Int32 {
  match self {
    ActionOk(_) => 200
    ActionErr(_) => 400
  }
}

///|
fn body_text_of(body : Json, key : String) -> String {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
/// 创建一个任务。
///
/// `tasks` 是工作台的任务看板项：这里只落一条 pending 记录，让看板能看见；
/// 「到点跑 Agent」走的是 `scheduled_jobs`（由 `serve` 里的调度循环执行，
/// 见 scheduler_runtime.mbt），不在这条路径上——任务本身还没有执行器
/// 把 `title` 变成一轮 Agent 运行，取消 / 状态流转已通。
pub async fn create_task(app : ConsoleApp, body : Json) -> ActionOutcome {
  let agent_id = body_text_of(body, "agent_id")
  let title = body_text_of(body, "title")
  guard title != "" else { return ActionErr("任务标题不能为空") }
  let found = @agent-engine.Agent::find(app.db, agent_id) catch { _ => None }
  let agent = match found {
    Some(value) => value
    None => {
      if agent_id == "" {
        return ActionErr("请先选择一个 Agent")
      }
      return ActionErr("Agent 不存在：" + agent_id)
    }
  }
  let workspace = app.data_dir + "/workspaces/" + agent.id()
  let task = @agent-engine.Task::create(
    app.db,
    agent.id(),
    None,
    title,
    workspace,
  ) catch {
    _ => return ActionErr("创建任务失败")
  }
  append_log(app.data_dir, "info", "task", "创建任务：" + task.id())
  publish_task_event(app, task.id(), task.state().to_string())
  ActionOk(
    Json::object({
      "id": Json::string(task.id()),
      "state": Json::string(task.state().to_string()),
      "workspace": Json::string(task.workspace()),
    }),
  )
}

///|
/// 取消一个任务（pending → cancelled）。
pub fn cancel_task(app : ConsoleApp, body : Json) -> ActionOutcome {
  let id = body_text_of(body, "id")
  guard id != "" else { return ActionErr("缺少任务 id") }
  @agent-engine.Task::transition(app.db, id, @agent-engine.TaskState::Cancelled) catch {
    _ =>
      return ActionErr("取消失败：任务不存在或状态不允许取消")
  }
  publish_task_event(app, id, "cancelled")
  ActionOk(
    Json::object({ "id": Json::string(id), "state": Json::string("cancelled") }),
  )
}

///|
/// 浏览数据目录（带路径围栏，禁越界）。
pub async fn browse_files(app : ConsoleApp, path : String) -> ActionOutcome {
  let target = if path == "" { "." } else { path }
  let entries = list_files(app.data_dir, target) catch {
    _ => return ActionErr("读取目录失败：" + target)
  }
  ActionOk(Json::array(entries))
}

///|
/// 文件管理器：读 / 写 / 建目录 / 删除（均带路径围栏）。
pub async fn files_action(
  app : ConsoleApp,
  action : String,
  path : String,
  body : Json,
) -> ActionOutcome {
  match action {
    "read" => {
      let text = read_file(app.data_dir, path) catch {
        ConsoleError::ConsoleError(message~) => return ActionErr(message)
      }
      ActionOk(Json::string(text))
    }
    "write" => {
      write_file(app.data_dir, path, body_text_of(body, "content")) catch {
        ConsoleError::ConsoleError(message~) => return ActionErr(message)
      }
      ActionOk(Json::object({ "path": Json::string(path) }))
    }
    "mkdir" => {
      make_dir(app.data_dir, path) catch {
        ConsoleError::ConsoleError(message~) => return ActionErr(message)
      }
      ActionOk(Json::object({ "path": Json::string(path) }))
    }
    "delete" => {
      delete_path(app.data_dir, path) catch {
        ConsoleError::ConsoleError(message~) => return ActionErr(message)
      }
      ActionOk(Json::object({ "path": Json::string(path) }))
    }
    _ => ActionErr("unknown_files_action")
  }
}

///|
/// 上游（provider）相关：列表 / 保存 / 删除。
pub async fn providers_action(
  app : ConsoleApp,
  action : String,
  body : Json,
) -> ActionOutcome {
  match action {
    "list" => {
      let items = list_providers(app.data_dir)
      let views : Array[Json] = []
      for item in items {
        views.push(item.to_json())
      }
      ActionOk(Json::array(views))
    }
    "save" => {
      let result = save_provider(
        app.data_dir,
        body_text_of(body, "name"),
        body_text_of(body, "base_url"),
        body_text_of(body, "key_ref"),
        body_text_of(body, "models"),
        api_key=body_text_of(body, "api_key"),
        protocol=body_text_of(body, "protocol"),
      )
      match result {
        ConfigOk(data) => ActionOk(data)
        ConfigErr(message) => ActionErr(message)
      }
    }
    "delete" => {
      let result = delete_provider(app.data_dir, body_text_of(body, "name"))
      match result {
        ConfigOk(data) => ActionOk(data)
        ConfigErr(message) => ActionErr(message)
      }
    }
    "discover" => {
      let result = discover_models(
        app.data_dir,
        body_text_of(body, "base_url"),
        body_text_of(body, "api_key"),
        body_text_of(body, "key_ref"),
        body_text_of(body, "protocol"),
      )
      match result {
        ConfigOk(data) => ActionOk(data)
        ConfigErr(message) => ActionErr(message)
      }
    }
    _ => ActionErr("未知操作：" + action)
  }
}
