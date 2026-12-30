///|
test "companion：情绪衰减与 JSON" {
  let emotion = @companion.Emotion::new(mood=80, energy=90, intimacy=50)
  emotion.decay(3)
  assert_eq(emotion.energy, 75)
  assert_eq(emotion.mood, 77)
  assert_eq(emotion.intimacy, 47)
  let restored = @companion.Emotion::from_json(emotion.to_json())
  assert_eq(restored.energy, 75)
}

///|
test "companion：日记与主动消息请求" {
  let diary = @companion.build_diary("2026-11-30", [
    "看了书", "和主人聊天",
  ])
  assert_true(diary.contains("2026-11-30"))
  assert_true(diary.contains("看了书"))
  let request = @companion.ProactiveRequest::new("想主人了", urgency=70)
  let json = request.to_json()
  assert_true(json.stringify().contains("想主人了"))
  assert_true(json.stringify().contains("quiet_hours"))
}

///|
test "companion：关系合并" {
  let a = @companion.Relationship::new(nickname="主人", preferences=["猫"], important_dates=[
    "生日",
  ])
  let b = @companion.Relationship::new(
    nickname="",
    preferences=["咖啡", "猫"],
    important_dates=["纪念日"],
  )
  let merged = @companion.merge(a, b)
  assert_eq(merged.nickname, "主人")
  assert_eq(merged.preferences.length(), 2)
  assert_eq(merged.important_dates.length(), 2)
}

///|
async test "companion：情绪持久化（emotion.yml）" {
  let dir = "/tmp/yanxin-companion-emotion-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时目录失败")
  }
  let path = dir + "/emotion.yml"
  let emotion = @companion.Emotion::new(mood=85, energy=65, intimacy=42)
  let saved = @companion.save_emotion(path, emotion) catch {
    _ => fail("保存情绪失败")
  }
  match saved {
    Ok(_) => ()
    Err(_) => fail("保存情绪失败")
  }
  assert_true(@fs.exists(path) catch { _ => false })
  let loaded = @companion.load_emotion(path) catch {
    _ => fail("加载情绪失败")
  }
  match loaded {
    Ok(restored) => {
      assert_eq(restored.mood, 85)
      assert_eq(restored.energy, 65)
      assert_eq(restored.intimacy, 42)
    }
    Err(_) => fail("加载情绪失败")
  }
  // 缺失文件返回错误
  let missing = @companion.load_emotion(dir + "/nope.yml") catch {
    _ => fail("缺失文件应返回 Err")
  }
  match missing {
    Ok(_) => fail("缺失文件不应成功")
    Err(_) => ()
  }
  // 损坏的 JSON 返回错误
  @fs.write_file(dir + "/bad.yml", @utf8.encode("{not json")) catch {
    _ => ()
  }
  let bad = @companion.load_emotion(dir + "/bad.yml") catch {
    _ => fail("损坏 JSON 应返回 Err")
  }
  match bad {
    Ok(_) => fail("损坏 JSON 不应成功")
    Err(_) => ()
  }
}

///|
async test "Y8：日记写入 Agent 级记忆" {
  let host = @testkit.RecordingHost::new()
  assert_true(
    @companion.write_diary(host.as_host(), "2026-12-29", ["看了书", "聊了天"]),
  )
  let memories = host.memories()
  assert_eq(memories.length(), 1)
  let item = memories[0].stringify()
  assert_true(item.contains("\"scope\":\"agent\""))
  assert_true(item.contains("\"scope_id\":\"\""))
  assert_true(item.contains("\"kind\":\"diary\""))
  assert_true(item.contains("\"visibility\":\"private\""))
  assert_true(item.contains("2026-12-29"))
  assert_true(item.contains("看了书"))
  // 空日期不写
  assert_false(@companion.write_diary(host.as_host(), "", ["事件"]))
  // 宿主写入失败返回 false
  host.set_fail_memory_write(true)
  assert_false(@companion.write_diary(host.as_host(), "2026-12-30", []))
}

///|
async test "Y8：主动消息提交通道走 message.send，由核心治理" {
  let host = @testkit.RecordingHost::new()
  let request = @companion.ProactiveRequest::new("惦记用户", urgency=70)
  let outcome = @companion.submit_proactive(
    host.as_host(),
    "milky",
    "u1",
    "今天过得怎么样？",
    request,
  )
  match outcome {
    Err(message) => fail("提交失败：\{message}")
    Ok(response) => assert_true(@companion.proactive_approved(response))
  }
  let sent = host.sent()
  assert_eq(sent.length(), 1)
  assert_eq(@sidecar.json_string(sent[0], "channel"), "milky")
  assert_eq(@sidecar.json_string(sent[0], "target"), "u1")
  assert_eq(@sidecar.json_string(sent[0], "content"), "今天过得怎么样？")
  assert_eq(@sidecar.json_string(sent[0], "reason"), "惦记用户")
  assert_eq(@sidecar.json_int(sent[0], "urgency", default=-1), 70)
  // 核心裁决拒绝时如实返回 denied，不绕过治理
  host.set_send_result(Json::object({
    "ok": Json::boolean(false),
    "denied": Json::string("免打扰时段"),
  }))
  match @companion.submit_proactive(
    host.as_host(),
    "milky",
    "u1",
    "在吗",
    request,
  ) {
    Err(_) => fail("核心拒绝不等于通道失败")
    Ok(response) => {
      assert_false(@companion.proactive_approved(response))
      assert_eq(@sidecar.json_string(response, "denied"), "免打扰时段")
    }
  }
  // 缺字段 / 宿主抛错都如实失败
  match @companion.submit_proactive(host.as_host(), "", "u1", "在吗", request) {
    Ok(_) => fail("缺 channel 应返回 Err")
    Err(message) => assert_true(message.contains("channel"))
  }
  host.set_fail_send(true)
  match @companion.submit_proactive(
    host.as_host(),
    "milky",
    "u1",
    "在吗",
    request,
  ) {
    Ok(_) => fail("宿主拒绝应返回 Err")
    Err(_) => ()
  }
}

///|
test "Y8：从对话提取关系记忆（称呼 / 偏好 / 重要日期）" {
  let result = @companion.extract_from_messages([
    "你可以叫我青名，生日是3月15日",
    "我喜欢猫和咖啡，2026-05-20是纪念日",
  ])
  assert_eq(result.nickname, "青名")
  assert_true(result.preferences.contains("猫"))
  assert_true(result.preferences.contains("咖啡"))
  assert_true(result.important_dates.contains("生日 3月15日"))
  assert_true(result.important_dates.contains("2026-05-20"))
  // 与已有关系合并，不丢原昵称
  let existing = @companion.Relationship::new(nickname="主人")
  let merged = @companion.merge(existing, result)
  assert_eq(merged.nickname, "主人")
  assert_true(merged.preferences.length() >= 2)
  let restored = @companion.Relationship::from_json(merged.to_json())
  assert_eq(restored.nickname, "主人")
  assert_eq(restored.preferences.length(), merged.preferences.length())
}

///|
async test "Y8：关系记忆写入 Agent 级记忆" {
  let host = @testkit.RecordingHost::new()
  let relationship = @companion.extract_relationship("叫我小青，喜欢猫")
  assert_true(@companion.save_relationship(host.as_host(), relationship))
  assert_eq(host.memories().length(), 1)
  let item = host.memories()[0].stringify()
  assert_true(item.contains("\"scope\":\"agent\""))
  assert_true(item.contains("\"kind\":\"relationship\""))
  assert_true(item.contains("小青"))
  assert_true(item.contains("猫"))
}

///|
async test "Y8：陪伴 sidecar 工具与事件走宿主提交通道" {
  let dir = "/tmp/yanxin-yanzhi-companion-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch { _ => () }
  let socket = dir + "/companion.sock"
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @sidecar.run(CompanionPlugin::new(), socket) catch { _ => () }
    }, no_wait=true)
    let core = @testkit.FakeCore::connect(group, socket) catch {
      _ => fail("连不上陪伴 sidecar")
    }
    let _ = core.boot(@companion.build_manifest(), Json::object({})) catch {
      _ => fail("boot 失败")
    }
    let diary = core.call_tool(
      "companion_diary",
      Json::object({
        "date": Json::string("2026-12-29"),
        "events": Json::array([Json::string("看书")]),
      }),
    ) catch {
      _ => fail("companion_diary 失败")
    }
    assert_true(diary.stringify().contains("\"ok\":true"))
    let relation = core.call_tool(
      "companion_relationship",
      Json::object({ "text": Json::string("叫我阿青，喜欢咖啡") }),
    ) catch {
      _ => fail("companion_relationship 失败")
    }
    assert_true(relation.stringify().contains("阿青"))
    let proactive = core.call_tool(
      "companion_proactive",
      Json::object({
        "channel": Json::string("milky"),
        "target": Json::string("u1"),
        "content": Json::string("今天好吗"),
        "reason": Json::string("主动关心"),
        "urgency": Json::number(60.0),
      }),
    ) catch {
      _ => fail("companion_proactive 失败")
    }
    assert_true(proactive.stringify().contains("\"ok\":true"))
    assert_true(core.host_call_count("host/memory.write") >= 2)
    assert_true(core.host_call_count("host/message.send") >= 1)
    let _ = core.stop() catch { _ => Json::null() }
  })
  @fs.rmdir(dir, recursive=true) catch { _ => () }
}
