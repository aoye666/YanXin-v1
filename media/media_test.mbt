///|
/// 表情包选择 + 图片理解请求 + 语音元数据。
test "media：表情包 / 视觉 / 语音" {
  let stickers = @media.builtin_stickers()
  let picked = @media.pick_sticker("今天好开心！", stickers)
  match picked {
    Some(sticker) => assert_eq(sticker.name, "开心")
    None => fail("应该选中开心")
  }
  assert_true(@media.pick_sticker("普通的话", stickers) is None)
  let request = @media.build_vision_request("https://example.com/a.png")
  assert_true(request.stringify().contains("image_url"))
  let voice = @media.voice_meta(3)
  assert_true(voice.stringify().contains("silk"))
}
