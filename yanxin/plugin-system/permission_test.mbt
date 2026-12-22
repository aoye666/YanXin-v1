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

///|
fn make_manifest_with(
  permissions : Array[String],
  capabilities : Array[String],
) -> @plugin-system.Manifest raise {
  let text = "{\"id\":\"a.b\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\",\"entry\":{\"linux-x64\":\"bin/x\"},\"permissions\":[" +
    permissions.map(fn(p) { "\"" + p + "\"" }).join(",") +
    "],\"capabilities\":[" +
    capabilities.map(fn(c) { "\"" + c + "\"" }).join(",") +
    "]}"
  @plugin-system.parse_manifest(text, "/tmp/p")
}

///|
fn denied_message(
  manifest : @plugin-system.Manifest,
  method_name : String,
) -> String {
  try {
    @plugin-system.check_rpc_permission(manifest, method_name) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @plugin-system.PermissionError::PermissionError(message~) => message
    _ => "other"
  }
}

///|
test "能力：已声明放行、未声明拒绝、未知能力拒绝" {
  let manifest = make_manifest_with([], ["tool"]) catch { _ => fail("构造失败") }
  @plugin-system.require_capability(manifest, "tool") catch {
    _ => fail("已声明能力应放行")
  }
  let outcome = try {
    @plugin-system.require_capability(manifest, "event") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  let unknown = try {
    @plugin-system.require_capability(manifest, "root") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(unknown, "rejected")
}

///|
test "RPC 方法门：tool/call 要 tool，event/dispatch 要 event，未登记方法拒绝" {
  let tool_only = make_manifest_with([], ["tool"]) catch { _ => fail("构造失败") }
  @plugin-system.check_rpc_permission(tool_only, "tool/call") catch {
    _ => fail("tool/call 应放行")
  }
  @plugin-system.check_rpc_permission(tool_only, "tool/list") catch {
    _ => fail("tool/list 应放行")
  }
  assert_true(
    denied_message(tool_only, "event/dispatch").contains("permission_denied"),
  )
  // 生命周期方法不设门：没声明任何能力也要能启动、停止、被健康检查
  let bare = make_manifest_with([], []) catch { _ => fail("构造失败") }
  for method_name in ["plugin/init", "plugin/start", "plugin/stop", "plugin/health"] {
    @plugin-system.check_rpc_permission(bare, method_name) catch {
      _ => fail("生命周期方法应放行：\{method_name}")
    }
  }
  assert_true(
    denied_message(bare, "tool/call").contains("permission_denied"),
  )
  // fail-closed：没登记的方法一律拒绝
  assert_true(denied_message(bare, "admin/shutdown").contains("permission_denied"))
}

///|
test "host 方法门：写存储 / 发消息 / 读写记忆要对应权限，日志与读存储不设门" {
  let none = make_manifest_with([], []) catch { _ => fail("构造失败") }
  let allowed = ["host/log", "host/storage.get"]
  for method_name in allowed {
    @plugin-system.check_host_permission(none, method_name) catch {
      _ => fail("应放行：\{method_name}")
    }
  }
  for method_name in [
    "host/storage.set", "host/message.send", "host/memory.recall", "host/memory.write",
  ] {
    assert_true(denied_host_message(none, method_name).contains("permission_denied"))
  }
  let full = make_manifest_with(@plugin-system.all_permissions, []) catch {
    _ => fail("构造失败")
  }
  for method_name in [
    "host/log", "host/storage.get", "host/storage.set", "host/message.send", "host/memory.recall",
    "host/memory.write",
  ] {
    @plugin-system.check_host_permission(full, method_name) catch {
      _ => fail("应放行：\{method_name}")
    }
  }
  assert_true(denied_host_message(full, "host/root.exec").contains("permission_denied"))
}

///|
fn denied_host_message(
  manifest : @plugin-system.Manifest,
  method_name : String,
) -> String {
  try {
    @plugin-system.check_host_permission(manifest, method_name) catch {
      e => raise e
    }
    "accepted"
  } catch {
    @plugin-system.PermissionError::PermissionError(message~) => message
    _ => "other"
  }
}
