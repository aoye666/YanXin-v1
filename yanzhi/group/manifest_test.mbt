///|
test "group manifest：通过 plugin-system 校验" {
  let manifest = @group.build_manifest()
  let parsed = @plugin-system.parse_manifest(
    manifest.stringify(),
    "/tmp/plugins/group",
  ) catch {
    _ => fail("group manifest 未被 plugin-system 接受")
  }
  assert_eq(parsed.id(), "yanzhi.group")
  assert_eq(parsed.api_version(), "1")
  assert_eq(parsed.entry(), "bin/group")
  assert_true(parsed.has_permission("channel.read"))
  assert_true(parsed.has_permission("memory.write"))
  assert_true(parsed.has_permission("message.send"))
  assert_false(parsed.has_permission("network.http"))
  assert_true(parsed.capabilities().contains("event"))
}
