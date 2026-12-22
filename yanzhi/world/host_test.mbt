///|
async test "world host：事件写 World 记忆桶，失败要报 false 而不是吞掉" {
  let host = @testkit.RecordingHost::new()
  let event = Json::object({
    "type": Json::string("say"),
    "content": Json::string("世界里的第一句话"),
  })
  assert_true(@world.write_event(host.as_host(), "w1", event))
  let memories = host.memories()
  assert_eq(memories.length(), 1)
  assert_true(memories[0].stringify().contains("\"scope\":\"world\""))
  assert_true(memories[0].stringify().contains("\"scope_id\":\"w1\""))
  assert_true(
    memories[0].stringify().contains("\"visibility\":\"world\""),
  )
  assert_true(
    memories[0].stringify().contains("\"source\":\"world-plugin\""),
  )
  // 宿主不可用：必须返回 false，调用方才能把事件留在 pending
  host.set_fail_memory_write(true)
  assert_false(@world.write_event(host.as_host(), "w1", event))
  // 空正文不写
  assert_false(
    @world.write_event(
      host.as_host(),
      "w1",
      Json::object({ "type": Json::string("action") }),
    ),
  )
}

///|
async test "world host：快照往返（状态 + pending）与落盘失败" {
  let host = @testkit.RecordingHost::new()
  let state = @world.default_world()
  let pending = [
    Json::object({
      "type": Json::string("say"),
      "content": Json::string("还没写进记忆的一句话"),
    }),
  ]
  assert_true(@world.save_snapshot(host.as_host(), state, pending))
  assert_true(host.stored(@world.WORLD_STATE_KEY) is Some(_))
  // load_snapshot 读回同一份快照
  let loaded = match @world.load_snapshot(host.as_host()) {
    Some(value) => @world.restore_snapshot(value)
    None => None
  }
  match loaded {
    Some((restored_state, restored_pending)) => {
      assert_eq(restored_state.entities().length(), 2)
      assert_eq(restored_state.places().length(), 2)
      assert_eq(restored_pending.length(), 1)
      assert_true(
        restored_pending[0].stringify().contains("还没写进记忆的一句话"),
      )
    }
    None => fail("快照没能恢复")
  }
  // 损坏的快照 → None，调用方退回世界模板
  assert_true(
    @world.restore_snapshot(Json::string("not-object")) is None,
  )
  assert_true(
    @world.restore_snapshot(
      Json::object({ "state": Json::string("坏数据") }),
    ) is None,
  )
  // 存储不可用 → false
  host.set_fail_storage(true)
  assert_false(@world.save_snapshot(host.as_host(), state, pending))
}
