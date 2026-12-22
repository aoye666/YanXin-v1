///|
test "preset manifest：通过 plugin-system 校验" {
  let manifest = @preset.build_manifest()
  let parsed = @plugin-system.parse_manifest(
    manifest.stringify(),
    "/tmp/plugins/preset",
  ) catch {
    _ => fail("preset manifest 未被 plugin-system 接受")
  }
  assert_eq(parsed.id(), "yanzhi.preset")
  assert_eq(parsed.api_version(), "1")
  assert_eq(parsed.entry(), "bin/preset")
  assert_true(parsed.capabilities().contains("ui"))
  assert_true(parsed.config_schema().contains("worldTemplate"))
}
