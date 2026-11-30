///|
test "world：默认世界与 JSON 往返" {
  let state = @world.default_world()
  assert_eq(state.entities().length(), 2)
  assert_eq(state.places().length(), 2)
  let json = state.to_json()
  let restored = @world.WorldState::from_json(json) catch {
    _ => fail("反序列化失败")
  }
  assert_eq(restored.entities().length(), 2)
  assert_eq(restored.places().length(), 2)
  assert_eq(restored.find_entity("小研") is Some(_), true)
}

///|
test "world：60 秒一拍与窗口" {
  let state = @world.default_world()
  assert_eq(@world.advance(state, 60_000.0), 1)
  assert_eq(state.tick, 1)
  assert_eq(@world.advance(state, 180_000.0), 2)
  assert_eq(state.tick, 3)
  // 同一拍不重复推进
  assert_eq(@world.advance(state, 180_000.0), 0)
  // 窗口：09:00-18:00 内 10:00 允许，20:00 不允许
  let window = @world.TickWindow::new(9, 0, 18, 0)
  assert_true(@world.in_window(10 * 60, window))
  assert_false(@world.in_window(20 * 60, window))
  // 跨夜窗口：22:00-06:00
  let night = @world.TickWindow::new(22, 0, 6, 0)
  assert_true(@world.in_window(23 * 60, night))
  assert_true(@world.in_window(2 * 60, night))
  assert_false(@world.in_window(12 * 60, night))
}

///|
test "world：工具 status / look / act / say" {
  let state = @world.default_world()
  assert_true(@world.status_json(state).stringify().contains("\"entities\":2"))
  let look = @world.look_json(state, "小研") catch {
    _ => fail("look 失败")
  }
  assert_true(look.stringify().contains("住在房间里"))
  let bad = try {
    let _ = @world.look_json(state, "不存在") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(bad, "rejected")
  let acted = @world.act_json(state, "看书", target="书桌") catch {
    _ => fail("act 失败")
  }
  assert_true(acted.stringify().contains("看书"))
  let said = @world.say_json(state, "今天天气不错") catch {
    _ => fail("say 失败")
  }
  assert_true(said.stringify().contains("\"ok\":true"))
  assert_eq(state.events().length(), 2)
}

///|
test "world：世界页与记忆映射" {
  let state = @world.default_world()
  let _ = @world.say_json(state, "你好") catch { _ => fail("say 失败") }
  let page = @world.page_data(state)
  assert_true(page.stringify().contains("小研"))
  assert_true(page.stringify().contains("你好"))
  let memory = @world.event_to_memory(
    Json::object({
      "type": Json::string("say"),
      "content": Json::string("你好"),
    }),
  )
  assert_true(memory.stringify().contains("\"visibility\":\"world\""))
  assert_true(memory.stringify().contains("\"source\":\"world-plugin\""))
}

///|
async test "world：事件写入 World 记忆桶" {
  let path = "/tmp/yanzhi-world-mem-\{@env.now()}.db"
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@memory.memory_migration()]) catch {
    _ => fail("迁移失败")
  }
  let bucket = @memory.Bucket::get_or_create(db, "a1", @memory.World, "w1") catch {
    _ => fail("创建桶失败")
  }
  let event = Json::object({
    "type": Json::string("say"),
    "content": Json::string("世界里的第一句话"),
  })
  let item = @world.write_event_to_memory(db, bucket, event) catch {
    _ => fail("写入世界记忆失败")
  }
  assert_true(item.content().contains("第一句话"))
  db.close()
  @fs.remove(path) catch {
    _ => ()
  }
}
