///|
test "退避：指数增长并在上限封顶" {
  assert_eq(@plugin-system.backoff_ms(500, 0, 30_000), 500)
  assert_eq(@plugin-system.backoff_ms(500, 1, 30_000), 1000)
  assert_eq(@plugin-system.backoff_ms(500, 2, 30_000), 2000)
  assert_eq(@plugin-system.backoff_ms(500, 3, 30_000), 4000)
  // 封顶
  assert_eq(@plugin-system.backoff_ms(500, 10, 30_000), 30_000)
}

///|
test "监督器：初始状态为 inactive" {
  let manifest = @plugin-system.parse_manifest(
    "{\"id\":\"a.b\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/x\"}}",
    "/tmp/p",
  ) catch {
    _ => fail("构造失败")
  }
  let supervisor = @plugin-system.PluginSupervisor::new(manifest)
  assert_eq(supervisor.state().to_string(), "inactive")
  assert_eq(supervisor.restarts(), 0)
  assert_eq(supervisor.last_error(), "")
}

///|
test "degraded：连续失败达到阈值才判 degraded，成功一次清零" {
  let failures = @plugin-system.ConsecutiveFailures::new(threshold=3)
  // 第 1、2 次：未达阈值
  let (w1, d1) = failures.record_failure()
  assert_false(d1)
  assert_eq(w1.count(), 1)
  let (w2, d2) = w1.record_failure()
  assert_false(d2)
  assert_eq(w2.count(), 2)
  // 第 3 次：达到阈值
  let (w3, d3) = w2.record_failure()
  assert_true(d3)
  assert_eq(w3.count(), 3)
  // 成功一次：连续失败窗口清零，重新累计
  let w4 = w3.reset()
  assert_eq(w4.count(), 0)
  let (w5, d5) = w4.record_failure()
  assert_false(d5)
  assert_eq(w5.count(), 1)
}

///|
test "degraded：默认阈值 3；非法阈值回落 3；阈值 1 首次即 degraded" {
  let d = @plugin-system.ConsecutiveFailures::new()
  assert_eq(d.threshold(), 3)
  // 阈值非正数回落到默认 3
  let illegal = @plugin-system.ConsecutiveFailures::new(threshold=0)
  assert_eq(illegal.threshold(), 3)
  let (i1, id1) = illegal.record_failure()
  assert_false(id1)
  let (i2, id2) = i1.record_failure()
  assert_false(id2)
  let (i3, id3) = i2.record_failure()
  assert_true(id3)
  // 阈值 1：首次失败即 degraded
  let one = @plugin-system.ConsecutiveFailures::new(threshold=1)
  let (_w, od) = one.record_failure()
  assert_true(od)
}

///|
test "drain：宽限毫秒归一（非正数按 0 处理）" {
  assert_eq(@plugin-system.drain_grace_ms(0), 0)
  assert_eq(@plugin-system.drain_grace_ms(-1), 0)
  assert_eq(@plugin-system.drain_grace_ms(-500), 0)
  assert_eq(@plugin-system.drain_grace_ms(150), 150)
}

///|
async test "drain：没有旧进程时不调用钩子，也不等待" {
  let called : Array[Bool] = []
  let drain_hook : @plugin-system.DrainHook? = Some(
    async fn(_proc : @plugin-system.PluginProcess) {
      called.push(true)
    },
  )
  @plugin-system.drain_and_stop(None, drain_ms=50, drain=drain_hook)
  assert_eq(called.length(), 0)
}

///|
async test "卸载：先按 id 停进程（没有运行中进程时跳过），再删记录与目录" {
  let base = "/tmp/yanxin-plugins-uninstall-\{@env.now().to_string()}"
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  let dir = base + "/demo"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("建目录失败")
  }
  @fs.write_file(
    dir + "/manifest.json",
    @utf8.encode(
      #|{"id":"yanxin.demo","version":"0.1.0","apiVersion":"1","type":"native","entry":{"linux-x64":"bin/x"}}
    ),
  ) catch {
    _ => fail("写 manifest 失败")
  }
  let db = temp_db("uninstall")
  let result = @plugin-system.scan_plugins(base) catch {
    _ => fail("扫描失败")
  }
  assert_eq(result.manifests().length(), 1)
  @plugin-system.register_plugin(db, result.manifests()[0]) catch {
    _ => fail("注册失败")
  }
  let before = @plugin-system.list_plugins(db) catch {
    _ => []
  }
  assert_eq(before.length(), 1)
  // 先停运行中的进程：这里没有进程，必须无操作而不是报错
  @plugin-system.stop_plugin_by_id("yanxin.demo")
  @plugin-system.uninstall_plugin(db, "yanxin.demo") catch {
    _ => fail("卸载失败")
  }
  let after = @plugin-system.list_plugins(db) catch {
    _ => []
  }
  assert_eq(after.length(), 0)
  let still = @fs.exists(dir) catch {
    _ => true
  }
  assert_false(still)
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}
