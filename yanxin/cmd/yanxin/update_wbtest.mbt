///|
test "parse_release_manifest：读到 channel / version / download / sha256" {
  let text = "{\"channel\":\"stable\",\"version\":\"0.2.0\"," +
    "\"download\":\"https://example.invalid/yanxin-linux-x64.tar.gz\"," +
    "\"sha256\":\"0123456789abcdef\"}"
  match parse_release_manifest(text) {
    Some(manifest) => {
      assert_eq(manifest.channel, "stable")
      assert_eq(manifest.version, "0.2.0")
      assert_eq(manifest.download, "https://example.invalid/yanxin-linux-x64.tar.gz")
      assert_eq(manifest.sha256, "0123456789abcdef")
    }
    None => fail("合法清单应当解析成功")
  }
}

///|
test "parse_release_manifest：可选字段缺省与非法清单" {
  match parse_release_manifest("{\"version\":\"1.2.3\"}") {
    Some(manifest) => {
      assert_eq(manifest.channel, "stable")
      assert_eq(manifest.download, "")
      assert_eq(manifest.sha256, "")
    }
    None => fail("只有 version 的清单也应当可用")
  }
  assert_true(parse_release_manifest("{}") is None)
  assert_true(parse_release_manifest("{\"version\":\"dev\"}") is None)
  assert_true(parse_release_manifest("{\"version\":\"1.2.3.4\"}") is None)
  assert_true(parse_release_manifest("not json") is None)
  assert_true(parse_release_manifest("[1,2,3]") is None)
}

///|
/// 从清单字符串直接走一遍 check_update，方便断言。
fn check_against(current : String, manifest_text : String) -> UpdateCheck? {
  match parse_release_manifest(manifest_text) {
    Some(manifest) => check_update(current, manifest)
    None => None
  }
}

///|
test "check_update：只有清单版本更新才提示" {
  match check_against("0.1.0", "{\"version\":\"0.2.0\"}") {
    Some(check) => {
      assert_true(check.update_available)
      assert_eq(check.current_version, "0.1.0")
      assert_eq(check.latest_version, "0.2.0")
    }
    None => fail("应当能比较")
  }
  match check_against("0.2.0", "{\"version\":\"0.2.0\"}") {
    Some(check) => assert_false(check.update_available)
    None => fail("应当能比较")
  }
  match check_against("0.3.0", "{\"version\":\"0.2.0\"}") {
    Some(check) => assert_false(check.update_available)
    None => fail("应当能比较")
  }
  // 预发布版比同版本正式版旧
  match check_against("0.2.0-rc.1", "{\"version\":\"0.2.0\"}") {
    Some(check) => assert_true(check.update_available)
    None => fail("应当能比较")
  }
  assert_true(check_against("unknown", "{\"version\":\"0.2.0\"}") is None)
}

///|
async test "read_manifest_source：本地文件与不存在的文件" {
  let root = @fs.tmpdir(prefix="yanxin-ops-update-")
  let path = root + "/release-manifest.json"
  @fs.write_file(
    path,
    "{\"channel\":\"stable\",\"version\":\"0.2.0\",\"download\":\"https://example.invalid/pkg.tar.gz\"}",
  )
  match read_manifest_source(path) {
    Some(text) =>
      match parse_release_manifest(text) {
        Some(manifest) => {
          assert_eq(manifest.version, "0.2.0")
          assert_eq(manifest.download, "https://example.invalid/pkg.tar.gz")
        }
        None => fail("本地清单应当能解析")
      }
    None => fail("本地清单应当能读到")
  }
  assert_true(read_manifest_source(root + "/missing.json") is None)
  @fs.rmdir(root, recursive=true)
}
