///|
/// 注册定时任务委托工具：`schedule_add`。
///
/// `spec` 的含义随 `kind` 变化：`cron` 五字段 / `interval` 秒数 / `once` epoch 毫秒。
pub fn register_schedule_tools(
  registry : ToolRegistry,
  scheduler : @scheduler.Scheduler,
) -> Unit {
  registry.upsert(
    Tool::new(
      "schedule_add",
      "新增定时任务（cron / interval / once）",
      Write,
      async fn(args) {
        let name = arg_string(args, "name")
        let kind_text = arg_string(args, "kind")
        let spec = arg_string(args, "spec")
        guard name != "" else { raise tool_error("name 不能为空") }
        guard spec != "" else { raise tool_error("spec 不能为空") }
        let kind = @scheduler.JobKind::from_string(kind_text) catch {
          _ => raise tool_error("未知任务类型：\{kind_text}")
        }
        let payload = arg_string(args, "payload")
        let id = "job-" + @env.now().to_string()
        let draft = @scheduler.Job::new(id, name, kind, spec, payload~)
        let next = draft.next_fire(
          @env.now().to_double(),
          scheduler.tz_offset_minutes(),
        ) catch {
          _ => raise tool_error("任务规格非法：\{spec}")
        }
        let job = @scheduler.Job::new(
          id,
          name,
          kind,
          spec,
          payload~,
          next_fire_at=next,
        )
        scheduler.save(job) catch {
          _ => raise tool_error("保存定时任务失败")
        }
        let next_value = match next {
          Some(value) => Json::number(value)
          None => Json::null()
        }
        ok_result(
          Json::object({ "id": Json::string(id), "next_fire_at": next_value }),
        )
      },
      parameters="{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"},\"kind\":{\"type\":\"string\"},\"spec\":{\"type\":\"string\"},\"payload\":{\"type\":\"string\"}},\"required\":[\"name\",\"kind\",\"spec\"]}",
    ),
  )
}
