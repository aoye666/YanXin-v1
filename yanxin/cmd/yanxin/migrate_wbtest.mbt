///|
/// 造一个带人格 / 记忆 / 配置样本的旧研心目录，返回根路径。
async fn make_legacy_dir() -> String {
  let root = @fs.tmpdir(prefix="yanxin-ops-migrate-src-")
  @fs.write_file(root + "/AGENTS.md", "你是研心")
  @fs.write_file(root + "/SOUL.md", "SOUL")
  @fs.write_file(root + "/identity.yml", "name: yanxin")
  @fs.write_file(root + "/config.yml", "log_level: info")
  @fs.write_file(
    root + "/memories.json",
    "[{\"content\":\"用户喜欢猫\",\"kind\":\"preference\",\"importance\":80}," +
    "{\"content\":\"用户住在杭州\"}]",
  )
  @fs.mkdir(root + "/presets", recursive=true, allow_exist=true)
  @fs.write_file(root + "/presets/chat.yml", "preset: chat")
  @fs.mkdir(root + "/memory", recursive=true, allow_exist=true)
  @fs.write_file(
    root + "/memory/extra.json",
    "{\"memories\":[{\"content\":\"群主喜欢猫\"}]}",
  )
  @fs.write_file(root + "/unmapped.txt", "这一份不迁移")
  root
}

///|
/// 按分类数映射条数。
fn count_category(entries : Array[MigrationEntry], category : String) -> Int32 {
  let mut count = 0
  for entry in entries {
    if entry.category == category {
      count = count + 1
    }
  }
  count
}

///|
async test "plan_migration：人格 / 记忆 / 配置三类映射与未映射" {
  let from = make_legacy_dir()
  let to = @fs.tmpdir(prefix="yanxin-ops-migrate-dst-")
  let entries = plan_migration(from, to)
  assert_eq(count_category(entries, "persona"), 4)
  assert_eq(count_category(entries, "config"), 1)
  assert_eq(count_category(entries, "memory"), 2)
  // 人格文件映射到新 Agent 目录；配置也放 Agent 目录。
  let mut persona_targets = ""
  let mut memory_entries = 0
  let mut memory_files = 0
  for entry in entries {
    if entry.category == "persona" {
      persona_targets = persona_targets + entry.target + ","
    }
    if entry.category == "memory" && entry.action == "import" {
      memory_files = memory_files + 1
      memory_entries = memory_entries + entry.entries
    }
  }
  assert_true(
    persona_targets.has_prefix(to + "/agents/migrated/"),
  )
  // 根目录 memories.json 2 条 + memory/extra.json 1 条
  assert_eq(memory_files, 2)
  assert_eq(memory_entries, 3)
  // dry-run（只调 plan_migration）不碰目标目录。
  assert_eq(@fs.readdir(to).length(), 0)
  let unmapped = list_unmapped(from)
  assert_eq(unmapped.join(","), "unmapped.txt")
  @fs.rmdir(from, recursive=true)
  @fs.rmdir(to, recursive=true)
}

///|
async test "apply_migration：把记忆导入 SQLite，重跑不重复导入" {
  let from = @fs.tmpdir(prefix="yanxin-ops-migrate-src-")
  @fs.write_file(from + "/AGENTS.md", "你是研心")
  @fs.write_file(from + "/config.yml", "log_level: info")
  @fs.write_file(
    from + "/memories.json",
    "[{\"content\":\"用户喜欢猫\",\"kind\":\"preference\",\"importance\":80}," +
    "{\"content\":\"用户住在杭州\"}]",
  )
  let to = @fs.tmpdir(prefix="yanxin-ops-migrate-dst-")
  let entries = plan_migration(from, to)
  apply_migration(to, entries)
  assert_true(@fs.exists(to + "/agents/migrated/AGENTS.md"))
  assert_true(@fs.exists(to + "/agents/migrated/config.yml"))
  assert_true(@fs.exists(to + "/agents/migrated/memory/memories.json"))
  let db = @storage.Db::open(to + "/data/yanxin.db") catch {
    _ => fail("迁移后应当能打开数据库")
  }
  let agent_count = db.query_int(
    "SELECT COUNT(*) FROM agents WHERE id = 'migrated'",
  ) catch {
    _ => fail("查询 agent 失败")
  }
  match agent_count {
    Some(count) => assert_eq(count, 1L)
    None => fail("查询 agent 应当有结果")
  }
  let first = db.query_int("SELECT COUNT(*) FROM memories") catch {
    _ => fail("查询 memories 失败")
  }
  match first {
    Some(count) => assert_eq(count, 2L)
    None => fail("应当有 2 条记忆")
  }
  db.close()
  // 再跑一遍：同一个来源不再重复导入。
  apply_migration(to, entries)
  let db2 = @storage.Db::open(to + "/data/yanxin.db") catch {
    _ => fail("重跑后应当能打开数据库")
  }
  let second = db2.query_int("SELECT COUNT(*) FROM memories") catch {
    _ => fail("重跑后查询 memories 失败")
  }
  match second {
    Some(count) => assert_eq(count, 2L)
    None => fail("重跑后仍应只有 2 条记忆")
  }
  db2.close()
  @fs.rmdir(from, recursive=true)
  @fs.rmdir(to, recursive=true)
}
