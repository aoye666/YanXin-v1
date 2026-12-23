///|
/// `yanxin channel …`：渠道账号的运维命令。
///
/// 目前只服务 QQ 官方机器人这一条链路，但结构是按「协议无关」写的：
/// 凭据永远是 vault 里的一段 JSON，`channel_accounts` 只留 `key_ref`。
///
/// ```bash
/// yanxin channel qq   --data-dir DIR --app-id ID --app-secret SECRET --agent yanzhi
/// yanxin channel list --data-dir DIR
/// yanxin channel off  --data-dir DIR --account qq-main
/// ```

///|
fn print_channel_help() -> Unit {
  println("用法: yanxin channel <子命令> [选项]")
  println("")
  println("  qq    接入 QQ 官方机器人（WebSocket）")
  println("        --app-id <id>        QQ 开放平台 AppID")
  println(
    "        --app-secret <s>     AppSecret（写进 vault，不落 config.yml）",
  )
  println(
    "        --agent <id>         绑定到哪个 Agent（默认 yanzhi）",
  )
  println("        --account <id>       账号 ID（默认 qq-main）")
  println(
    "        --environment <env>  production / sandbox（默认 production）",
  )
  println("  list  列出渠道账号")
  println("  off   停用一个账号（--account <id>）")
  println("")
  println("公共选项：--data-dir <dir>")
}

///|
fn channel_arg(
  args : Array[String],
  name : String,
  fallback : String,
) -> String {
  match arg_value(args, name) {
    Some(value) => value
    None => fallback
  }
}

///|
pub async fn command_channel(args : Array[String]) -> Unit {
  if args.length() < 3 {
    print_channel_help()
    return
  }
  let sub = args[2]
  if sub == "--help" || sub == "-h" {
    print_channel_help()
    return
  }
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  @platform.ensure_layout(dirs) catch {
    _ => {
      println("初始化数据目录失败")
      append_cli_audit(
        dirs.root, "channel", args, false, detail="初始化数据目录失败",
      )
      @env.exit(1)
    }
  }
  let db = @storage.Db::open(dirs.db_file) catch {
    _ => {
      println("打开数据库失败")
      append_cli_audit(
        dirs.root, "channel", args, false, detail="打开数据库失败",
      )
      @env.exit(1)
    }
  }
  @storage.migrate(db, [
    @channel-gateway.channel_migration(),
    @agent-engine.agent_engine_migration(),
  ]) catch {
    _ => {
      println("数据库迁移失败")
      db.close()
      append_cli_audit(
        dirs.root, "channel", args, false, detail="数据库迁移失败",
      )
      @env.exit(1)
    }
  }
  let registry = @channel-gateway.AccountRegistry::new(db)
  let mut audit_ok = true
  let mut audit_detail = ""
  match sub {
    "qq" => {
      let app_id = channel_arg(args, "--app-id", "")
      let app_secret = channel_arg(args, "--app-secret", "")
      if app_id == "" || app_secret == "" {
        println("缺少 --app-id / --app-secret")
        db.close()
        append_cli_audit(
          dirs.root, "channel", args, false, detail="缺少 --app-id / --app-secret",
        )
        @env.exit(2)
      }
      let account_id = channel_arg(args, "--account", "qq-main")
      let agent = channel_arg(args, "--agent", "yanzhi")
      let environment = channel_arg(args, "--environment", "production")
      let key_ref = "qq_official_" + account_id
      let payload = Json::object({
        "app_id": Json::string(app_id),
        "app_secret": Json::string(app_secret),
      }).stringify()
      let stored = @web-console.store_api_key(dirs.root, key_ref, payload) catch {
        _ => false
      }
      if !stored {
        println("凭据写入 vault 失败")
        db.close()
        append_cli_audit(
          dirs.root, "channel", args, false, detail="凭据写入 vault 失败",
        )
        @env.exit(1)
      }
      let account = @channel-gateway.ChannelAccount::new(
        account_id,
        "qq-official",
        agent,
        endpoint=environment,
        key_ref~,
      )
      registry.save(account) catch {
        _ => {
          println("写入账号注册表失败")
          db.close()
          append_cli_audit(
            dirs.root, "channel", args, false, detail="写入账号注册表失败",
          )
          @env.exit(1)
        }
      }
      println(
        "已登记 QQ 官方账号：\{account_id}（agent=\{agent}，environment=\{environment}，凭据=vault:\{key_ref}）",
      )
      println("重启控制台后生效：systemctl restart yanxin-v1")
      audit_detail = "qq account=\{account_id} agent=\{agent}"
    }
    "list" => {
      let accounts = registry.list() catch {
        _ => {
          println("读取账号失败")
          db.close()
          append_cli_audit(
            dirs.root, "channel", args, false, detail="读取账号失败",
          )
          @env.exit(1)
        }
      }
      if accounts.length() == 0 {
        println("（没有渠道账号）")
      }
      for account in accounts {
        println(
          "\{account.id}\t\{account.protocol}\tagent=\{account.agent}\tenabled=\{account.enabled}\tkey_ref=\{account.key_ref}\tendpoint=\{account.endpoint}",
        )
      }
      audit_detail = "list accounts=\{accounts.length().to_string()}"
    }
    "off" => {
      let account_id = channel_arg(args, "--account", "")
      if account_id == "" {
        println("缺少 --account")
        db.close()
        append_cli_audit(
          dirs.root, "channel", args, false, detail="缺少 --account",
        )
        @env.exit(2)
      }
      registry.set_enabled(account_id, false) catch {
        _ => {
          println("停用失败")
          db.close()
          append_cli_audit(
            dirs.root, "channel", args, false, detail="停用失败",
          )
          @env.exit(1)
        }
      }
      println("已停用：\{account_id}")
      audit_detail = "off account=\{account_id}"
    }
    _ => {
      println("未知子命令：\{sub}")
      print_channel_help()
      audit_ok = false
      audit_detail = "未知子命令：\{sub}"
    }
  }
  append_cli_audit(dirs.root, "channel", args, audit_ok, detail=audit_detail)
  db.close()
}
