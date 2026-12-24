///|
/// boot.md 路径。
pub fn boot_path(agent_root : String) -> String {
  agent_root + "/boot.md"
}

///|
/// 初始化完成标记路径。
pub fn boot_done_path(agent_root : String) -> String {
  agent_root + "/.boot_done"
}

///|
/// 人格三件套路径。
pub fn persona_path(agent_root : String, name : String) -> String {
  agent_root + "/" + name
}

///|
async fn exists(path : String) -> Bool {
  @fs.exists(path) catch {
    _ => false
  }
}

///|
/// 初始化是否已完成：三份人格文件都在，且已写入完成标记。
pub async fn is_initialized(agent_root : String) -> Bool {
  let has_persona = exists(persona_path(agent_root, "AGENTS.md")) &&
    exists(persona_path(agent_root, "SOUL.md")) &&
    exists(persona_path(agent_root, "USER.md"))
  has_persona && exists(boot_done_path(agent_root))
}

///|
/// 是否需要继续初始化（boot.md 存在且未完成）。
pub async fn needs_boot(agent_root : String) -> Bool {
  exists(boot_path(agent_root)) && !exists(boot_done_path(agent_root))
}

///|
/// 销毁 boot.md 并写入完成标记（初始化完成后调用）。
pub async fn destroy_boot(agent_root : String) -> Bool {
  if exists(boot_path(agent_root)) {
    @fs.remove(boot_path(agent_root)) catch {
      _ => return false
    }
  }
  @fs.write_file(boot_done_path(agent_root), @utf8.encode("initialized\n")) catch {
    _ => return false
  }
  !exists(boot_path(agent_root)) && exists(boot_done_path(agent_root))
}

///|
/// 是否需要写 boot.md（既没有 boot.md，也没有完成标记）。
pub async fn should_write_boot(agent_root : String) -> Bool {
  !exists(boot_path(agent_root)) && !exists(boot_done_path(agent_root))
}

///|
/// spec 用词别名：是否需要写 boot.md（等价 `should_write_boot`）。
pub async fn write_boot(agent_root : String) -> Bool {
  should_write_boot(agent_root)
}

///|
/// spec 用词别名：初始化是否已完成（等价 `is_initialized`）。
pub async fn boot_completed(agent_root : String) -> Bool {
  is_initialized(agent_root)
}

///|
/// 初始化完成后的收尾：已完成时删除 boot.md（幂等，未完成时不做任何事）。
pub async fn finalize_boot(agent_root : String) -> Bool {
  if is_initialized(agent_root) {
    destroy_boot(agent_root)
  } else {
    true
  }
}
