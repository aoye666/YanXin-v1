///|
/// 服务状态：starting / running / restarting / failed / stopped。
pub struct Supervisor {
  specs : Array[ServiceSpec]
  restarts : Map[String, Int32]
  last_exit : Map[String, Int32]
  status : Map[String, String]
  logger : @log.Logger?
}

///|
pub fn Supervisor::new(
  specs : Array[ServiceSpec],
  logger~ : @log.Logger? = None,
) -> Supervisor {
  { specs, restarts: Map([]), last_exit: Map([]), status: Map([]), logger, }
}

///|
/// 子进程崩溃 / 启动失败时写结构化日志：记录服务名、退出码、重启次数与退避时长，
/// 不写命令行与环境变量（避免泄密）。
async fn log_restart(
  logger : @log.Logger?,
  spec : ServiceSpec,
  code : Int32,
  restarts : Int32,
  backoff : Int32,
  event : String,
) -> Unit {
  match logger {
    Some(value) => {
      let metadata = Json::object({
        "service": Json::string(spec.name),
        "exit_code": Json::number(code.to_double()),
        "restart_count": Json::number(restarts.to_double()),
        "backoff_ms": Json::number(backoff.to_double()),
      })
      value.log(
        @log.Warn,
        "process",
        "子进程 \{spec.name} 异常退出，准备重启",
        category="service",
        event=event,
        metadata=metadata,
      )
    }
    None => ()
  }
}

///|
pub fn Supervisor::restart_count(self : Supervisor, name : String) -> Int32 {
  match self.restarts.get(name) {
    Some(count) => count
    None => 0
  }
}

///|
pub fn Supervisor::last_exit_code(self : Supervisor, name : String) -> Int32? {
  self.last_exit.get(name)
}

///|
pub fn Supervisor::status_of(self : Supervisor, name : String) -> String {
  match self.status.get(name) {
    Some(value) => value
    None => "unknown"
  }
}

///|
/// 监督一个服务：启动 → 等 ready → 等退出 → 退避 → 重启。
/// 子进程随 task group 取消而终止（`@proc.spawn` 的取消处理器负责）。
async fn Supervisor::supervise_one(
  self : Supervisor,
  group : @async.TaskGroup[Unit],
  spec : ServiceSpec,
) -> Unit {
  let mut backoff = spec.restart_delay_ms
  for ;; {
    self.status[spec.name] = "starting"
    let process = @proc.spawn(group, spec.cmd, spec.args, extra_env=spec.env) catch {
      _ => {
        self.status[spec.name] = "failed"
        log_restart(
          self.logger,
          spec,
          -1,
          self.restart_count(spec.name) + 1,
          backoff,
          "process_spawn_failed",
        )
        @async.sleep(backoff)
        backoff = if backoff * 2 > spec.max_backoff_ms {
          spec.max_backoff_ms
        } else {
          backoff * 2
        }
        continue
      }
    }
    @async.sleep(spec.ready_delay_ms)
    let early = process.try_wait() catch { _ => None }
    if early is None {
      self.status[spec.name] = "running"
    }
    let code = process.wait() catch { _ => -1 }
    let previous = self.restart_count(spec.name)
    self.restarts[spec.name] = previous + 1
    self.last_exit[spec.name] = code
    self.status[spec.name] = "restarting"
    log_restart(
      self.logger,
      spec,
      code,
      previous + 1,
      backoff,
      "process_crashed",
    )
    @async.sleep(backoff)
    backoff = if backoff * 2 > spec.max_backoff_ms {
      spec.max_backoff_ms
    } else {
      backoff * 2
    }
  }
}

///|
/// 启动所有服务并阻塞，直到所在 task group 被取消。
/// 取消时 task group 会先取消每个子任务，`@proc.spawn` 的默认取消处理器
/// 负责向子进程发 SIGTERM 并在超时后强杀，因此不会留下孤儿进程。
pub async fn Supervisor::run(self : Supervisor) -> Unit {
  @async.with_task_group(group => {
    for spec in self.specs {
      group.spawn_bg(() => self.supervise_one(group, spec))
    }
  })
}
