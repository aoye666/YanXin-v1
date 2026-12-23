///|
/// 建一个带渠道表的 app（TOFU 那条 INSERT 用的就是这些列）。
async fn channel_app(tag : String) -> (@web-console.ConsoleApp, String) {
  let db = @storage.Db::open("/tmp/yanxin-chan-\{tag}-\{@env.now()}.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
    @channel-gateway.channel_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let dir = @fs.tmpdir(prefix="yanxin-chan-dir-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  (@web-console.ConsoleApp::new(db, data_dir=dir), dir)
}

///|
async test "渠道 TOFU：首条私聊记主人，重复不重复记，陌生人不是主人" {
  let (app, dir) = channel_app("tofu")
  let owner = "OPENID-A"
  assert_true(@web-console.qq_is_owner(app, "qq-main", owner))
  // 第二次还要认得出是主人（之前 id/updated_at 列写错，每次都当首次）
  assert_true(@web-console.qq_is_owner(app, "qq-main", owner))
  let rows = app.db.query_int(
    "SELECT COUNT(*) FROM identities WHERE channel = 'qq-official'",
  ) catch {
    _ => None
  }
  assert_eq(rows, Some(1L))
  // 别人不是主人
  assert_false(@web-console.qq_is_owner(app, "qq-main", "OPENID-B"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
test "渠道名：空协议回落 web" {
  assert_eq(@web-console.channel_name(""), "web")
  assert_eq(@web-console.channel_name("qq-official"), "qq-official")
}

///|
async test "渠道：主人表按渠道隔离（milky / onebot11 各自 TOFU）" {
  let (app, dir) = channel_app("owner-iso")
  assert_true(@web-console.channel_is_owner(app, "milky", "acc-m", "MILKY-1"))
  assert_false(@web-console.channel_is_owner(app, "milky", "acc-m", "MILKY-2"))
  // onebot11 还没主人：第一句话的人记成它自己的主人，不被 milky 的表影响
  assert_true(@web-console.channel_is_owner(app, "onebot11", "acc-o", "OB-1"))
  assert_false(@web-console.channel_is_owner(app, "onebot11", "acc-o", "MILKY-1"))
  let rows = app.db.query_int("SELECT COUNT(*) FROM identities") catch {
    _ => None
  }
  assert_eq(rows, Some(2L))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
