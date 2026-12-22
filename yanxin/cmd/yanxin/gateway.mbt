///|
/// `yanxin gateway`：启动本地 AI 网关（OpenAI 兼容）。
///
/// 默认只监听 `127.0.0.1`，端口取 `config.yml` 的 `gateway.port`（缺省 38100）。
/// provider 的 key 通过 `llm.providers[].key_ref` 引用 vault 条目。
///
/// `--help` / `-h` 只打印用法后退出 0，不启动网关（同 `console` 的理由）。
pub async fn command_gateway(args : Array[String]) -> Unit {
  if has_flag(args, "--help") || has_flag(args, "-h") {
    println("用法: yanxin gateway [--data-dir <dir>]")
    println("")
    println("  --data-dir <dir>  数据目录（默认 ~/.yanxin）")
    println(
      "  监听地址/端口取 config.yml 的 gateway.host / gateway.port",
    )
    return
  }
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  @platform.ensure_layout(dirs) catch {
    error => {
      println("初始化数据目录失败")
      @env.exit(1)
    }
  }
  let raw = @config.load_yaml_file(dirs.config_file) catch {
    error => {
      println("读取配置失败")
      @env.exit(1)
    }
  }
  let config = @llm-gateway.parse_gateway_config(raw) catch {
    error => {
      println("网关配置无效")
      @env.exit(1)
    }
  }
  @llm-gateway.validate_references(config) catch {
    error => {
      println("网关配置引用无效")
      @env.exit(1)
    }
  }
  let db = @storage.Db::open(dirs.db_file) catch {
    error => {
      println("打开数据库失败")
      @env.exit(1)
    }
  }
  @storage.migrate(db, [@llm-gateway.usage_migration()]) catch {
    error => {
      println("usage 表迁移失败")
      db.close()
      @env.exit(1)
    }
  }
  let host = parse_host(config.listen_host)
  let server = @http.Server(@socket.Addr::new(host, config.listen_port)) catch {
    _ => {
      println(
        "网关监听失败：\{config.listen_host}:\{config.listen_port}",
      )
      db.close()
      @env.exit(1)
    }
  }
  let port = server.addr.port()
  println(
    Json::object({
      "event": Json::string("gateway_start"),
      "host": Json::string(config.listen_host),
      "port": Json::number(port.to_double()),
      "providers": Json::number(config.providers.length().to_double()),
      "models": Json::number(config.aliases.length().to_double()),
    }).stringify(),
  )
  @signal.set_global_cancellation_signals([
    @signal.Signal::SIGINT,
    @signal.Signal::SIGTERM,
  ])
  // 取消（SIGTERM / SIGINT）是**协作式**的：`catch` 捕获不到它，
  // 清理必须放在 `defer` 里，否则 `gateway_stop` 永远不会打印。
  defer {
    server.close()
    db.close()
    println(Json::object({ "event": Json::string("gateway_stop") }).stringify())
  }
  // key 解析：YANXIN_KEY_<REF> 环境变量 > 数据目录 vault（控制台里粘贴加密保存的）
  // > YANXIN_KEY 全局。vault 读取是 async，先解析进表，闭包只查表。
  let vault_keys : Map[String, String] = Map([])
  for provider in config.providers {
    let secret = @web-console.lookup_api_key(dirs.root, provider.key_ref) catch {
      _ => ""
    }
    vault_keys[provider.key_ref] = secret
  }
  let key_lookup = fn(reference : String) -> String {
    match @env.get_env_var(@web-console.key_env_name(reference)) {
      Some(value) if value != "" => value
      _ =>
        match vault_keys.get(reference) {
          Some(value) if value != "" => value
          _ =>
            match @env.get_env_var("YANXIN_KEY") {
              Some(value) => value
              None => ""
            }
        }
    }
  }
  let limiter = @llm-gateway.Limiter::new(config.governance.max_concurrency)
  server.run_forever((request, _reader, conn) => {
    @llm-gateway.handle_request(
      config,
      key_lookup,
      Some(db),
      request,
      conn,
      limiter~,
    )
  })
}

///
/// 解析 provider 密钥：优先读环境变量 `YANXIN_KEY_<REF>`（大写、非字母数字转 `_`），
/// 其次读 `YANXIN_KEY`（单 provider 场景），都没有则返回空串。
//

///|
/// 真实密钥不进配置文件；环境变量由 systemd / Docker secret 注入。
fn lookup_key(reference : String) -> String {
  let upper = reference.to_upper()
  let mut env_name = "YANXIN_KEY_"
  for ch in upper {
    let is_alnum = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9')
    if is_alnum {
      env_name = env_name + ch.to_string()
    } else {
      env_name = env_name + "_"
    }
  }
  match @env.get_env_var(env_name) {
    Some(value) => value
    None =>
      match @env.get_env_var("YANXIN_KEY") {
        Some(value) => value
        None => ""
      }
  }
}

///|
/// 把配置里的 host 字符串转成 `Addr::new` 需要的 UInt32（仅支持 IPv4 回环/通配）。
fn parse_host(host : String) -> UInt32 {
  if host == "0.0.0.0" {
    0U
  } else {
    0x7F000001U
  }
}
