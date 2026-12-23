///|
/// 定时任务运行时：把调度器的 `on_fire` 接到 Agent 上。
///
/// `Scheduler::run` 是无限循环（到点触发），由 `serve` 和渠道运行时并列
/// 挂在同一个 task group 里；进程退出 / 服务重启时随任务组一起取消。
///
/// payload 约定（JSON 字符串）：
/// ```json
/// {"agent_id": "yanzhi", "prompt": "早上好，说一句今天的话"}
/// ```
/// 有约定时按会话 `scheduler:<job_id>` 跑一轮对话；没约定时只留日志与事件，
/// 让「先建个空任务看看能不能触发」的行为可观测。

///|
priv struct ScheduledPrompt {
  agent_id : String
  prompt : String
}

///|
fn parse_scheduled_payload(payload : String) -> ScheduledPrompt {
  if payload == "" {
    return { agent_id: "", prompt: "" }
  }
  let parsed = @json.parse(payload) catch { _ => return { agent_id: "", prompt: "" } }
  match parsed {
    Object(fields) =>
      {
        agent_id: match fields.get("agent_id") {
          Some(String(value)) => value
          _ => ""
        },
        prompt: match fields.get("prompt") {
          Some(String(value)) => value
          _ => ""
        },
      }
    _ => { agent_id: "", prompt: "" }
  }
}

///|
/// 发一条调度事件到 SSE（`/api/events/logs` 订阅者能看到每一轮的
/// fired / skipped / failed / load_failed）。
fn publish_scheduler_event(
  app : ConsoleApp,
  job_id : String,
  status : String,
  message~ : String = "",
) -> Unit {
  let hub = sse_hub_for(app.data_dir)
  let data = Json::object({
    "job_id": Json::string(job_id),
    "status": Json::string(status),
    "message": Json::string(message),
    "at_ms": Json::number(@env.now().to_double()),
  })
  ignore(hub.publish("logs", "scheduler", data))
}

///|
/// 定时任务到点：有 `agent_id` + `prompt` 就跑一轮 Agent，否则只记录。
///
/// 失败时抛错，让调度器把这一轮记成 `failed`（任务本身继续按 `spec` 排下一次）。
/// 无人值守入口**不授信**：审批门是 `Normal`，危险工具（shell / 出网）仍被拦下。
pub async fn fire_scheduled_job(
  app : ConsoleApp,
  job : @scheduler.Job,
) -> Unit {
  append_log(
    app.data_dir,
    "info",
    "scheduler",
    "定时任务触发：\{job.id()}（\{job.name()}）",
  )
  let spec = parse_scheduled_payload(job.payload())
  if spec.agent_id == "" || spec.prompt == "" {
    append_log(
      app.data_dir,
      "info",
      "scheduler",
      "任务 \{job.id()}：payload 未约定 agent_id/prompt，只记录不执行",
    )
    return
  }
  let failed : Ref[String] = Ref("")
  let outcome : ChatOutcome? = try {
    Some(
      send_message(
        app.db,
        app.data_dir,
        spec.agent_id,
        "scheduler:" + job.id(),
        spec.prompt,
        channel="scheduler",
      ),
    )
  } catch {
    err => {
      failed.val = match err {
        ChatError::ChatError(message~) => message
        _ => "定时任务执行失败"
      }
      None
    }
  }
  match outcome {
    Some(value) => {
      append_log(
        app.data_dir,
        "info",
        "scheduler",
        "任务 \{job.id()} 完成：\{value.content.length()} 字（session=\{value.session_id}）",
      )
    }
    None => {
      append_log(
        app.data_dir,
        "error",
        "scheduler",
        "任务 \{job.id()} 失败：\{failed.val}",
      )
      raise chat_error(failed.val)
    }
  }
}

///|
/// 启动调度循环（与 `run_channels` 一样常驻；被 task group 取消时干净退出）。
pub async fn start_scheduler(
  app : ConsoleApp,
  poll_interval_ms~ : Int32 = 1000,
) -> Unit {
  let scheduler = app.scheduler
  scheduler.run(
    async fn(job) { fire_scheduled_job(app, job) },
    poll_interval_ms~,
    fire_timeout_ms=120_000,
    on_event=fn(event) {
      match event {
        @scheduler.JobEvent::Fired(job~, ..) =>
          publish_scheduler_event(app, job.id(), "fired")
        @scheduler.JobEvent::Skipped(job~, ..) =>
          publish_scheduler_event(app, job.id(), "skipped", message="窗口外")
        @scheduler.JobEvent::Failed(job~, message~, ..) =>
          publish_scheduler_event(app, job.id(), "failed", message~)
        @scheduler.JobEvent::LoadFailed(message~) =>
          publish_scheduler_event(app, "", "load_failed", message~)
      }
    },
  )
}
