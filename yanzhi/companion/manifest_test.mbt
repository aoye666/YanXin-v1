///|
test "companion manifest：通过 plugin-system 校验" {
  let manifest = @companion.build_manifest()
  let parsed = @plugin-system.parse_manifest(
    manifest.stringify(),
    "/tmp/plugins/companion",
  ) catch {
    _ => fail("companion manifest 未被 plugin-system 接受")
  }
  assert_eq(parsed.id(), "yanzhi.companion")
  assert_eq(parsed.api_version(), "1")
  assert_eq(parsed.entry(), "bin/companion")
  assert_true(parsed.has_permission("memory.write"))
  assert_true(parsed.has_permission("message.send"))
  assert_false(parsed.has_permission("shell.exec"))
  assert_true(parsed.capabilities().contains("tool"))
}
