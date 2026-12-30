///|
/// 任务页恢复与产物（W9）。
///
/// - `resume_task`：paused → running 直接恢复；终态任务按同 Agent / 标题新建一条，
///   让用户真的能「重跑」，而不是只能在终态上吃一个状态转移错误。
/// - `task_artifacts`：合并 `task_runs` 运行记录与任务工作区里的产物文件，
///   路径经 `resolve_workspace_path` 围栏，不越界读数据目录其它文件。

///|
pub async fn resume_task(app : ConsoleApp, body : Json) -> ActionOutcome {
  let id = body_string(body, "id")
  guard id != "" else { return ActionErr("缺少任务 id") }
  let task = @agent-engine.Task::find(app.db, id) catch {
    _ => return ActionErr("读取任务失败")
  }
  let current = match task {
    Some(value) => value
    None => return ActionErr("任务不存在：\{id}")
  }
  if current.state.can_transition(@agent-engine.TaskState::Running) {
    let resumed = try {
      @agent-engine.Task::resume(app.db, id)
      true
    } catch {
      _ => false
    }
    if !resumed {
      return ActionErr("恢复任务失败")
    }
    publish_task_event(app, id, "running")
    return ActionOk(
      Json::object({ "id": Json::string(id), "state": Json::string("running") }),
    )
  }
  // 终态任务：以相同 Agent / 标题 / 工作区新建一条，留追溯字段。
  let created = @agent-engine.Task::create(
    app.db,
    current.agent_id(),
    None,
    current.title(),
    current.workspace(),
  ) catch {
    _ => return ActionErr("重建任务失败")
  }
  append_log(
    app.data_dir,
    "info",
    "task",
    "从任务 \{id} 恢复新建任务 \{created.id()}",
  )
  publish_task_event(app, created.id(), created.state().to_string())
  ActionOk(
    Json::object({
      "id": Json::string(created.id()),
      "state": Json::string(created.state().to_string()),
      "resumed_from": Json::string(id),
    }),
  )
}

///|
/// 任务运行记录 + 产物列表。
pub async fn task_artifacts(
  app : ConsoleApp,
  task_id : String,
) -> ActionOutcome {
  guard task_id != "" else { return ActionErr("缺少任务 id") }
  let task = @agent-engine.Task::find(app.db, task_id) catch {
    _ => return ActionErr("读取任务失败")
  }
  let current = match task {
    Some(value) => value
    None => return ActionErr("任务不存在：\{task_id}")
  }
  let escaped = task_id.replace_all(old="'", new="''")
  let rows = app.db.query_rows(
    "SELECT id, attempt, started_at, finished_at, exit_code, summary FROM task_runs WHERE task_id = '" +
    escaped +
    "' ORDER BY attempt DESC LIMIT 50",
  ) catch {
    _ => []
  }
  let runs : Array[Json] = []
  for row in rows {
    let finished = if row.is_null(3) {
      Json::null()
    } else {
      Json::number(row.get_int(3).to_double())
    }
    let exit_code = if row.is_null(4) {
      Json::null()
    } else {
      Json::number(row.get_int(4).to_double())
    }
    runs.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "attempt": Json::number(row.get_int(1).to_double()),
        "started_at": Json::number(row.get_int(2).to_double()),
        "finished_at": finished,
        "exit_code": exit_code,
        "summary": Json::string(row.get_text(5)),
      }),
    )
  }
  let workspace = current.workspace()
  let files = list_files(workspace, ".") catch {
    _ => []
  }
  let artifacts : Array[Json] = []
  for file in files {
    match file {
      Object(fields) => {
        let name = match fields.get("name") {
          Some(String(text)) => text
          _ => ""
        }
        artifacts.push(
          Json::object({
            "name": Json::string(name),
            "is_dir": Json::boolean(setting_bool(file, "is_dir", false)),
          }),
        )
      }
      _ => ()
    }
  }
  ActionOk(
    Json::object({
      "task_id": Json::string(task_id),
      "state": Json::string(current.state().to_string()),
      "workspace": Json::string(workspace),
      "runs": Json::array(runs),
      "artifacts": Json::array(artifacts),
    }),
  )
}
