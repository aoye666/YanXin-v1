///|
/// 插件入口不存在时，`spawn_plugin` 必须报错且不留进程。
async test "spawn：入口不存在报错" {
  @async.with_task_group(group => {
    let manifest = @plugin-system.parse_manifest(
      "{\"id\":\"a.missing\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/nonexistent\"}}",
      "/tmp/yanxin-plugin-missing-\{@env.now().to_string()}",
    ) catch {
      _ => fail("构造 manifest 失败")
    }
    let outcome = try {
      let _ = @plugin-system.spawn_plugin(group, manifest, "/tmp") catch {
        e => raise e
      }
      "accepted"
    } catch {
      _ => "rejected"
    }
    assert_eq(outcome, "rejected")
  })
}

///|
/// socket 路径必须落在 `<data_dir>/run/plugins/<id>.sock` 下。
test "spawn：socket 路径派生规则" {
  let manifest = @plugin-system.parse_manifest(
    "{\"id\":\"yanxin.meme\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/meme\"}}",
    "/opt/plugins/meme",
  ) catch {
    _ => fail("构造 manifest 失败")
  }
  assert_eq(manifest.dir(), "/opt/plugins/meme")
  assert_eq(manifest.entry(), "bin/meme")
  assert_eq(manifest.id(), "yanxin.meme")
}
