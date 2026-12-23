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
  // provider key 只从数据目录 vault 读（spec：上游 Key 只从 vault 读取）。
  // 任一 key_ref 缺失就显式报错退出，不再回落环境变量 / 空串继续请求。
  let provider_keys = load_provider_keys(config, dirs.root) catch {
    error => {
      println("网关启动失败：\{@llm-gateway.LlmError::message(error)}")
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
  let service = @llm-gateway.LlmService::new(
    config,
    @llm-gateway.key_lookup_from_map(provider_keys),
    db=Some(db),
  )
  server.run_forever((request, _reader, conn) => {
    service.handle_http(request, conn)
  })
}

///|
/// 只从 vault 组装 provider 密钥表：任一 `key_ref` 缺失或为空就抛
/// `LlmError::Auth`，不读 `YANXIN_KEY_*` / `YANXIN_KEY`，也不返回空串。
///
/// vault 文件不存在时直接按「所有 key 都缺」处理；存在但解不开时给出
/// vault 损坏/主密钥不匹配的错误，避免误报成「只是没配置 key」。
async fn load_provider_keys(
  config : @llm-gateway.GatewayConfig,
  data_dir : String,
) -> Map[String, String] raise @llm-gateway.LlmError {
  let keys : Map[String, String] = Map([])
  let vault_exists = @fs.exists(@web-console.vault_path(data_dir)) catch {
    _ => false
  }
  if vault_exists {
    let vault = @web-console.open_vault(data_dir) catch { _ => None }
    match vault {
      Some(value) =>
        for provider in config.providers {
          match value.get(provider.key_ref) {
            Some(secret) if secret != "" => keys[provider.key_ref] = secret
            _ => ()
          }
        }
      None =>
        raise @llm-gateway.LlmError::Auth(
          message="无法解锁 provider 密钥 vault：\{@web-console.vault_path(data_dir)}",
        )
    }
  }
  @llm-gateway.provider_keys_from_lookup(config, fn(reference) {
    match keys.get(reference) {
      Some(value) if value != "" => Some(value)
      _ => None
    }
  })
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
