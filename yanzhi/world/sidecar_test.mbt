///|
/// 世界插件走完整 sidecar 生命周期：起进程内的 sidecar → FakeCore 连接 →
/// plugin/init（拿工具）→ plugin/start（本地 60 秒拍）→ tool/call →
/// 等真实时间推进一拍 → plugin/stop。
async test "world sidecar：入口能跑起来，四个世界工具按 spec 名字注册" {
  let dir = "/tmp/yanxin-yanzhi-world-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch { _ => () }
  let socket = dir + "/world.sock"
  let manifest = @world.build_manifest()
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @world.run_plugin(socket) catch { _ => () }
    }, no_wait=true)
    let core = @testkit.FakeCore::connect(group, socket) catch {
      _ => fail("连不上 sidecar")
    }
    let init = core.boot(
      manifest,
      Json::object({
        "tickSeconds": Json::number(1.0),
        "worldId": Json::string("w1"),
      }),
    ) catch {
      _ => fail("boot 失败")
    }
    // 工具按 SPEC 命名：world_status / world_look / world_act / world_say
    let tool_text = init.stringify()
    for name in ["world_status", "world_look", "world_act", "world_say"] {
      assert_true(tool_text.contains("\"name\":\"" + name + "\""))
    }
    // world_status
    let status = core.call_tool("world_status", Json::object({})) catch {
      _ => fail("world_status 调用失败")
    }
    assert_true(status.stringify().contains("\"tick\":"))
    // world_look：看实体
    let looked = core.call_tool(
      "world_look",
      Json::object({ "entity": Json::string("小研") }),
    ) catch {
      _ => fail("world_look 调用失败")
    }
    assert_true(looked.stringify().contains("住在房间里"))
    // world_act + world_say：世界事件立刻写进 World 记忆桶
    let acted = core.call_tool(
      "world_act",
      Json::object({
        "action": Json::string("看书"),
        "target": Json::string("书桌"),
      }),
    ) catch {
      _ => fail("world_act 调用失败")
    }
    assert_true(acted.stringify().contains("看书"))
    let said = core.call_tool(
      "world_say",
      Json::object({ "content": Json::string("今天天气不错") }),
    ) catch {
      _ => fail("world_say 调用失败")
    }
    assert_true(said.stringify().contains("\"ok\":true"))
    assert_true(core.host_call_count("host/memory.write") >= 2)
    // 世界状态落插件存储（重启能续上）
    assert_true(core.stored(@world.WORLD_STATE_KEY) is Some(_))
    // 本地拍：等过一个 1 秒拍点，tick 必须被真实时间推进
    @async.sleep(1_300)
    let health = core.health() catch { _ => fail("health 失败") }
    assert_true(health.stringify().contains("\"status\":\"healthy\""))
    assert_true(@sidecar.json_double(health, "tick", default=0.0) > 0.0)
    let _ = core.stop() catch { _ => fail("stop 失败") }
  })
  @fs.rmdir(dir, recursive=true) catch { _ => () }
}
