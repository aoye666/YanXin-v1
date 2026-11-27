///|
fn make_manifest(permissions : Array[String]) -> @plugin-system.Manifest raise {
  let text = "{\"id\":\"a.b\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/x\"},\"permissions\":[" +
    permissions.map(fn(p) { "\"" + p + "\"" }).join(",") +
    "]}"
  @plugin-system.parse_manifest(text, "/tmp/p")
}

///|
test "权限：已声明放行、未声明拒绝" {
  let manifest = make_manifest(["memory.read"]) catch {
    _ => fail("构造失败")
  }
  @plugin-system.require_permission(manifest, "memory.read") catch {
    _ => fail("已声明权限应放行")
  }
  let outcome = try {
    @plugin-system.require_permission(manifest, "shell.exec") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "权限：未知权限直接拒绝" {
  let manifest = make_manifest([]) catch { _ => fail("构造失败") }
  let outcome = try {
    @plugin-system.require_permission(manifest, "root.all") catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "权限：危险权限判定" {
  assert_true(@plugin-system.is_dangerous("shell.exec"))
  assert_true(@plugin-system.is_dangerous("network.http"))
  assert_false(@plugin-system.is_dangerous("memory.read"))
  let manifest = make_manifest(["memory.read", "shell.exec", "network.http"]) catch {
    _ => fail("构造失败")
  }
  let dangerous = @plugin-system.dangerous_of(manifest)
  assert_eq(dangerous.length(), 2)
}

///|
test "权限：全部 7 项都能识别" {
  let manifest = make_manifest(@plugin-system.all_permissions) catch {
    _ => fail("构造失败")
  }
  for permission in @plugin-system.all_permissions {
    @plugin-system.require_permission(manifest, permission) catch {
      _ => fail("权限应放行：\{permission}")
    }
  }
}
