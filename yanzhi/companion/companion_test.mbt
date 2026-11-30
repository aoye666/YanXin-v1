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
