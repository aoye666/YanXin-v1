///|
/// 运行时共享状态（请求处理任务与主任务共用）。
priv struct Runtime {
  host : RpcHost
  background : Background
  cond : @cond_var.Cond
  mut stopping : Bool
  mut initialized : Bool
  mut started : Bool
}

///|
/// 请求停止：主任务收到后收掉读循环与后台任务。
fn Runtime::request_stop(self : Runtime) -> Unit {
  self.stopping = true
  self.cond.broadcast()
}

///|
/// 处理一个核心请求。
async fn[P : Plugin] handle_request(
  plugin : P,
  runtime : Runtime,
  method_name : String,
  params : Json,
) -> Json raise SidecarError {
  match method_name {
    "plugin/init" => {
      guard !runtime.initialized else {
        raise sidecar_error("plugin/init 重复调用")
      }
      // 核心只授予声明过的能力；init 传了 permissions 就以它为准。
      match params {
        Object(map) =>
          match map.get("permissions") {
            Some(_) =>
              runtime.host.grant(json_string_array(params, "permissions"))
            None => ()
          }
        _ => ()
      }
      let host : &Host = runtime.host
      plugin.init(json_field(params, "config"), host)
      runtime.initialized = true
      Json::object({
        "ok": Json::boolean(true),
        "tools": tools_json(plugin.tools()),
      })
    }
    "plugin/start" => {
      guard runtime.initialized else {
        raise sidecar_error("plugin/start 之前必须先 plugin/init")
      }
      guard !runtime.started else {
        raise sidecar_error("plugin/start 重复调用")
      }
      let host : &Host = runtime.host
      plugin.start(runtime.background, host)
      runtime.started = true
      Json::object({ "ok": Json::boolean(true) })
    }
    "plugin/stop" => Json::object({ "ok": Json::boolean(true) })
    "plugin/health" => plugin.health()
    "tool/list" => Json::object({ "tools": tools_json(plugin.tools()) })
    "tool/call" => {
      guard runtime.started else {
        raise sidecar_error("插件未启动，不能调用工具")
      }
      let name = json_string(params, "name")
      guard name != "" else { raise sidecar_error("tool/call 缺少 name") }
      plugin.call_tool(name, json_field(params, "arguments"))
    }
    "event/dispatch" => {
      let event = json_string(params, "event")
      guard event != "" else { raise sidecar_error("event/dispatch 缺少 event") }
      plugin.on_event(event, json_field(params, "data"))
    }
    _ => raise sidecar_error("未知方法：\{method_name}")
  }
}

///|
/// 处理一个核心请求并回响应。
async fn[P : Plugin] handle_and_respond(
  plugin : P,
  runtime : Runtime,
  channel : Channel,
  id : Int32,
  method_name : String,
  params : Json,
) -> Unit {
  let outcome : Result[Json, String] = try {
    Ok(handle_request(plugin, runtime, method_name, params))
  } catch {
    SidecarError::SidecarError(message~) => Err(message)
  }
  match outcome {
    Ok(value) => channel.respond(id, value)
    Err(message) => channel.respond(id, Json::null(), error=message)
  }
  if method_name == "plugin/stop" {
    // 收尾要在读循环还活着时做：host 调用的回执靠它路由。
    plugin.stop()
    runtime.request_stop()
  }
}

///|
/// 读循环：核心的 Request 分派给任务处理，核心对 host 调用的 Response 按 id 路由。
async fn[P : Plugin] serve_connection(
  plugin : P,
  runtime : Runtime,
  channel : Channel,
  group : @async.TaskGroup[Unit],
) -> Unit {
  for ;; {
    let line = channel.conn.read_until("\n") catch { _ => break }
    match line {
      Some(text) => {
        let trimmed = text.trim()
        if trimmed == "" {
          continue
        }
        if !@ipc.within_limit(trimmed) {
          channel.respond(0, Json::null(), error="message too large")
          break
        }
        match @ipc.decode(trimmed) {
          Some(@ipc.Message::Request(id~, method_name~, params~)) =>
            group.spawn_bg(() => {
              handle_and_respond(plugin, runtime, channel, id, method_name, params)
            })
          Some(@ipc.Message::Response(id~, result~, error~)) =>
            channel.deliver(
              id,
              if error == "" {
                Outcome::Ok(result)
              } else {
                Outcome::Err(error)
              },
            )
          // 核心目前只发请求；事件帧留着以后用。
          Some(@ipc.Message::Event(..)) => ()
          None => channel.respond(0, Json::null(), error="invalid message")
        }
      }
      None => break
    }
  }
}

///|
/// 启动 sidecar：监听 `socket_path`，服务到核心断开或收到 `plugin/stop`。
///
/// 核心的 `spawn_plugin` 用 `--ipc <socket>` 拉起插件后会轮询 socket 文件是否出现，
/// 所以必须先 bind 再做别的。宿主能力走 `RpcHost`（同一条连接上的 `host/*` 请求）。
///
/// 错误类型是 `Error`：任务组的失败与取消原样传播，不在这里转换
/// （转换会把取消信号吞成普通错误）。
pub async fn[P : Plugin] run(plugin : P, socket_path : String) -> Unit raise Error {
  let server = @ipc.UdsServer::bind(socket_path) catch {
    _ => raise sidecar_error("监听插件 socket 失败：\{socket_path}")
  }
  let conn = server.accept() catch {
    _ => {
      server.close()
      raise sidecar_error("等待核心连接失败：\{socket_path}")
    }
  }
  let channel = Channel::new(conn)
  defer {
    channel.mark_closed()
    conn.close()
    server.close()
  }
  // init 之前先按 manifest 自己的声明授权；init 传了 permissions 再收敛。
  let granted = json_string_array(plugin.manifest(), "permissions")
  @async.with_task_group(group => {
    let runtime = Runtime::{
      host: RpcHost::new(channel, granted),
      background: { group, },
      cond: @cond_var.Cond::Cond(),
      stopping: false,
      initialized: false,
      started: false,
    }
    group.spawn_bg(
      () => {
        serve_connection(plugin, runtime, channel, group)
        channel.mark_closed()
        runtime.cond.broadcast()
      },
      no_wait=true,
    )
    // 看门狗：定期广播，让等待 host 回执的任务能核对截止时间。
    group.spawn_bg(
      () => {
        for ;; {
          @async.sleep(WATCHDOG_TICK_MS)
          channel.cond.broadcast()
        }
      },
      no_wait=true,
    )
    for ;; {
      if runtime.stopping || channel.closed {
        break
      }
      runtime.cond.wait()
    }
  })
}

///|
/// sidecar 可执行入口：解析 `--ipc <socket>` 并服务到结束。
pub async fn[P : Plugin] run_main(plugin : P) -> Unit {
  let args = @env.args()
  let mut socket = ""
  let mut index = 1
  while index < args.length() {
    if args[index] == "--ipc" && index + 1 < args.length() {
      socket = args[index + 1]
      index = index + 2
    } else {
      index = index + 1
    }
  }
  if socket == "" {
    eprintln("用法：<插件名> --ipc <socket 路径>")
    @env.exit(2)
  }
  run(plugin, socket) catch {
    SidecarError::SidecarError(message~) => {
      eprintln("sidecar 退出：" + message)
      @env.exit(1)
    }
    _ => {
      eprintln("sidecar 异常退出")
      @env.exit(1)
    }
  }
}
