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
