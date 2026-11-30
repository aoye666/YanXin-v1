///|
test "preset：manifest 与人格骨架" {
  let manifest = @preset.build_manifest()
  assert_true(manifest.stringify().contains("yanzhi.preset"))
  assert_true(manifest.stringify().contains("apiVersion"))
  let files = @preset.persona_skeleton()
  assert_eq(files.length(), 4)
  let mut found_boot = false
  for pair in files {
    if pair.0 == "boot.md" {
      found_boot = true
    }
    // 骨架里不能出现具体人格内容
    assert_false(pair.1.contains("小研会"))
  }
  assert_true(found_boot)
  assert_true(@preset.should_destroy_boot(true))
  assert_false(@preset.should_destroy_boot(false))
}
