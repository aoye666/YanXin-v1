///|
test "manifest：合法解析" {
  let text =
    #|{"id":"yanxin.meme","version":"0.1.0","apiVersion":"1","type":"native","entry":{"linux-x64":"bin/meme"},"permissions":["memory.read"],"capabilities":["tool"]}
  let manifest = @plugin-system.parse_manifest(text, "/tmp/p") catch {
    _ => fail("解析失败")
  }
  assert_eq(manifest.id(), "yanxin.meme")
  assert_eq(manifest.version(), "0.1.0")
  assert_eq(manifest.entry(), "bin/meme")
  assert_true(manifest.has_permission("memory.read"))
  assert_false(manifest.has_permission("shell.exec"))
  assert_eq(manifest.capabilities().length(), 1)
}

///|
test "manifest：缺 id 报错" {
  let text =
    #|{"version":"0.1.0","apiVersion":"1","type":"native","entry":{"linux-x64":"bin/x"}}
  let outcome = try {
    let _ = @plugin-system.parse_manifest(text, "/tmp/p") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "manifest：apiVersion 不兼容报错" {
  let text =
    #|{"id":"a.b","version":"0.1.0","apiVersion":"2","type":"native","entry":{"linux-x64":"bin/x"}}
  let outcome = try {
    let _ = @plugin-system.parse_manifest(text, "/tmp/p") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "manifest：未知权限报错" {
  let text =
    #|{"id":"a.b","version":"0.1.0","apiVersion":"1","type":"native","entry":{"linux-x64":"bin/x"},"permissions":["root"]}
  let outcome = try {
    let _ = @plugin-system.parse_manifest(text, "/tmp/p") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "manifest：平台不匹配报错" {
  let text =
    #|{"id":"a.b","version":"0.1.0","apiVersion":"1","type":"native","entry":{"windows-x64":"bin/x.exe"}}
  let outcome = try {
    let _ = @plugin-system.parse_manifest(text, "/tmp/p") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "manifest：非 native 类型报错" {
  let text =
    #|{"id":"a.b","version":"0.1.0","apiVersion":"1","type":"wasm","entry":{"linux-x64":"bin/x"}}
  let outcome = try {
    let _ = @plugin-system.parse_manifest(text, "/tmp/p") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}
