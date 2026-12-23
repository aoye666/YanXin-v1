///|
/// `yanxin migrate`：旧研心目录 → 新数据目录。
///
/// 映射分三类：
///   - persona：AGENTS.md / SOUL.md / USER.md / identity.yml，以及 presets/、personas/
///   - memory：memories.json / memory.json 与 memory/、memories/ 下的 JSON（导入 SQLite），
///     Markdown 记忆文件只归档不导入（ReMe JSON 导入尚无 Markdown 路径）
///   - config：config.yml / config.yaml（放进新 Agent 目录）
///
/// dry-run 只读旧目录并输出映射报告，不建目录、不碰数据库。

///|
/// 迁移后新 Agent 的 id。
let legacy_agent_id : String = "migrated"

///|
let legacy_persona_files : Array[String] = [
  "AGENTS.md",
  "SOUL.md",
  "USER.md",
  "boot.md",
  "identity.yml",
]

///|
let legacy_config_files : Array[String] = ["config.yml", "config.yaml"]

///|
let legacy_memory_files : Array[String] = ["memories.json", "memory.json"]

///|
/// 一条映射：旧目录里的某个文件 → 新数据目录里的位置。
struct MigrationEntry {
  category : String
  source : String
  relative : String
  target : String
  action : String
  entries : Int32
  note : String
}

///|
/// 递归列出目录下的普通文件，返回相对路径（相对于 `base`）。
async fn list_files_recursive(base : String) -> Array[String] {
  let out : Array[String] = []
  let names = @fs.readdir(base, include_hidden=true)
  for name in names {
    if name == "." || name == ".." {
      continue
    }
    let path = @platform.join([base, name])
    let kind = @fs.kind(path) catch { _ => @fs.FileKind::Unknown }
    if kind == @fs.FileKind::Directory {
      for child in list_files_recursive(path) {
        out.push(name + "/" + child)
      }
    } else if kind == @fs.FileKind::Regular {
      out.push(name)
    }
  }
  out
}

///|
/// 数一份 ReMe JSON 里可导入的记忆条数（与 `import_reme_json` 的判定一致）。
/// 不是合法 ReMe JSON 返回 `-1`。
fn count_reme_entries(text : String) -> Int32 {
  let value = @json.parse(text) catch { _ => return -1 }
  let items = match value {
    Array(items) => items
    Object(fields) =>
      match fields.get("memories") {
        Some(Array(items)) => items
        _ => return -1
      }
    _ => return -1
  }
  let mut count = 0
  for item in items {
    match item {
      Object(fields) =>
        match fields.get("content") {
          Some(String(content)) => if content != "" { count = count + 1 }
          _ => ()
        }
      _ => ()
    }
  }
  count
}

///|
/// 读文本文件；读不到或不是合法 UTF-8 返回 `None`。
async fn read_text_file(path : String) -> String? {
  let data = @fs.read_file(path) catch { _ => return None }
  let text = data.text() catch { _ => return None }
  Some(text)
}

///|
/// 把一个旧目录下的子目录加入映射。`only_json` 用于 memory 目录。
async fn collect_dir_entries(
  from : String,
  agent_dir : String,
  dir_name : String,
  category : String,
  only_json : Bool,
  entries : Array[MigrationEntry],
) -> Unit {
  let base = @platform.join([from, dir_name])
  if !@fs.exists(base) {
    return
  }
  let base_kind = @fs.kind(base) catch { _ => return }
  if base_kind != @fs.FileKind::Directory {
    return
  }
  for relative in list_files_recursive(base) {
    let source = @platform.join([base, relative])
    let target = @platform.join([agent_dir, dir_name, relative])
    let mut action = "copy"
    let mut count = 0
    let mut note = ""
    if only_json {
      if relative.has_suffix(".json") {
        match read_text_file(source) {
          Some(text) => {
            let parsed = count_reme_entries(text)
            if parsed < 0 {
              action = "skip"
              note = "不是可导入的 ReMe JSON"
            } else {
              action = "import"
              count = parsed
            }
          }
          None => {
            action = "skip"
            note = "读取失败"
          }
        }
      } else if relative.has_suffix(".md") {
        action = "copy"
        note = "Markdown 记忆只归档，未导入数据库"
      } else {
        continue
      }
    }
    entries.push({
      category,
      source,
      relative: dir_name + "/" + relative,
      target,
      action,
      entries: count,
      note,
    })
  }
}

///|
fn is_known_top_level(name : String) -> Bool {
  for file in legacy_persona_files {
    if name == file {
      return true
    }
  }
  for file in legacy_config_files {
    if name == file {
      return true
    }
  }
  for file in legacy_memory_files {
    if name == file {
      return true
    }
  }
  name == "presets" ||
  name == "personas" ||
  name == "persona" ||
  name == "memory" ||
  name == "memories" ||
  name == "config"
}

///|
/// 生成映射计划（只读）。
async fn plan_migration(from : String, to : String) -> Array[MigrationEntry] {
  let agent_dir = @platform.join([to, "agents", legacy_agent_id])
  let entries : Array[MigrationEntry] = []
  for name in legacy_persona_files {
    let source = @platform.join([from, name])
    if @fs.exists(source) {
      entries.push({
        category: "persona",
        source,
        relative: name,
        target: @platform.join([agent_dir, name]),
        action: "copy",
        entries: 0,
        note: "",
      })
    }
  }
  for name in legacy_config_files {
    let source = @platform.join([from, name])
    if @fs.exists(source) {
      entries.push({
        category: "config",
        source,
        relative: name,
        target: @platform.join([agent_dir, name]),
        action: "copy",
        entries: 0,
        note: "",
      })
    }
  }
  for name in legacy_memory_files {
    let source = @platform.join([from, name])
    if @fs.exists(source) {
      let (parsed, note) = match read_text_file(source) {
        Some(text) => {
          let count = count_reme_entries(text)
          if count < 0 {
            (-1, "不是可导入的 ReMe JSON")
          } else {
            (count, "")
          }
        }
        None => (-1, "读取失败")
      }
      let action = if parsed < 0 { "skip" } else { "import" }
      entries.push({
        category: "memory",
        source,
        relative: name,
        target: @platform.join([agent_dir, "memory", name]),
        action,
        entries: if parsed < 0 { 0 } else { parsed },
        note,
      })
    }
  }
  // 旧研心的人格资产可能是 persona/、personas/、presets/ 三种目录名；
  // 记忆是 memory/、memories/；配置是 config/。
  collect_dir_entries(
    from, agent_dir, "persona", "persona", false, entries,
  )
  collect_dir_entries(
    from, agent_dir, "presets", "persona", false, entries,
  )
  collect_dir_entries(
    from, agent_dir, "personas", "persona", false, entries,
  )
  collect_dir_entries(
    from, agent_dir, "config", "config", false, entries,
  )
  collect_dir_entries(
    from, agent_dir, "memory", "memory", true, entries,
  )
  collect_dir_entries(
    from, agent_dir, "memories", "memory", true, entries,
  )
  entries
}

///|
async fn list_unmapped(from : String) -> Array[String] {
  let out : Array[String] = []
  let names = @fs.readdir(from, include_hidden=false)
  for name in names {
    if name == "." || name == ".." || is_known_top_level(name) {
      continue
    }
    out.push(name)
  }
  out
}

///|
/// 复制单个文件；失败返回 `false`。
async fn copy_migration_file(source : String, target : String) -> Bool {
  let parent = parent_dir(target)
  @fs.mkdir(parent, recursive=true, allow_exist=true)
  let data = @fs.read_file(source) catch { _ => return false }
  @fs.write_file(target, data) catch { _ => return false }
  true
}

///|
/// 写映射报告（dry-run 与实跑都打印同一份，便于对照）。
fn print_migration_report(
  from : String,
  to : String,
  dry_run : Bool,
  entries : Array[MigrationEntry],
  unmapped : Array[String],
) -> Unit {
  let persona : Array[Json] = []
  let memory : Array[Json] = []
  let config : Array[Json] = []
  let found : Array[Json] = []
  for entry in entries {
    found.push(Json::string(entry.relative))
    let item = Json::object({
      "source": Json::string(entry.source),
      "target": Json::string(entry.target),
      "action": Json::string(entry.action),
      "entries": Json::number(entry.entries.to_double()),
      "note": Json::string(entry.note),
    })
    if entry.category == "persona" {
      persona.push(item)
    } else if entry.category == "memory" {
      memory.push(item)
    } else if entry.category == "config" {
      config.push(item)
    }
  }
  let unmapped_json : Array[Json] = []
  for name in unmapped {
    unmapped_json.push(Json::string(name))
  }
  println(
    Json::object({
      "from": Json::string(from),
      "to": Json::string(to),
      "dry_run": Json::boolean(dry_run),
      "agent_id": Json::string(legacy_agent_id),
      "categories": Json::object({
        "persona": Json::array(persona),
        "memory": Json::array(memory),
        "config": Json::array(config),
      }),
      "unmapped": Json::array(unmapped_json),
      "found": Json::array(found),
    }).stringify(),
  )
}

///|
/// 实跑：复制文件 + 建 Agent 记录 + 把记忆导入 SQLite。
async fn apply_migration(
  to : String,
  entries : Array[MigrationEntry],
  audit_argv~ : Array[String] = [],
) -> Unit {
  let target_dirs = @platform.data_dirs(to)
  @platform.ensure_layout(target_dirs) catch {
    error => {
      println("创建数据目录失败：\{error}")
      append_cli_audit(
        to, "migrate", audit_argv, false, detail="创建数据目录失败：\{error}",
      )
      @env.exit(1)
    }
  }
  let agent_dir = @platform.join([to, "agents", legacy_agent_id])
  let mut copied = 0
  for entry in entries {
    if entry.action == "copy" || entry.action == "import" {
      if copy_migration_file(entry.source, entry.target) {
        copied = copied + 1
      } else {
        println("复制失败：\{entry.source}")
      }
    }
  }
  @fs.mkdir(agent_dir, recursive=true, allow_exist=true) catch { _ => () }
  let db = @storage.Db::open(target_dirs.db_file) catch {
    @storage.SqliteError::SqliteError(message~) => {
      println("打开数据库失败：\{message}")
      append_cli_audit(
        to, "migrate", audit_argv, false, detail="打开数据库失败：\{message}",
      )
      @env.exit(1)
    }
  }
  @storage.migrate(
    db,
    [
      @agent-engine.agent_engine_migration(),
      @memory.memory_migration(),
    ],
  ) catch {
    @storage.SqliteError::SqliteError(message~) => {
      println("数据库迁移失败：\{message}")
      db.close()
      append_cli_audit(
        to, "migrate", audit_argv, false, detail="数据库迁移失败：\{message}",
      )
      @env.exit(1)
    }
  }
  let _ = @agent-engine.Agent::create(db, to, legacy_agent_id, "migrated") catch {
    @agent-engine.AgentError::AgentError(message~) => {
      println("创建迁移 Agent 失败：\{message}")
      db.close()
      append_cli_audit(
        to, "migrate", audit_argv, false, detail="创建迁移 Agent 失败：\{message}",
      )
      @env.exit(1)
    }
  }
  let bucket = @memory.Bucket::get_or_create(
    db,
    legacy_agent_id,
    @memory.Agent,
    "",
  ) catch {
    @memory.BucketError::BucketError(message~) => {
      println("创建记忆桶失败：\{message}")
      db.close()
      append_cli_audit(
        to, "migrate", audit_argv, false, detail="创建记忆桶失败：\{message}",
      )
      @env.exit(1)
    }
  }
  // 已经导入过的来源不再重复导入（重跑 migrate 不会把记忆翻倍）。
  let imported : Map[String, Bool] = Map([])
  let imports = @memory.list_imports(db) catch { _ => [] }
  for record in imports {
    let (source, _, _) = record
    imported[source] = true
  }
  let mut memory_files = 0
  let mut memories = 0
  for entry in entries {
    if entry.category == "memory" && entry.action == "import" {
      memory_files = memory_files + 1
      let source_tag = "migrate:" + entry.relative
      if imported.contains(source_tag) {
        println("跳过已导入的记忆文件：\{entry.relative}")
        continue
      }
      let data = @fs.read_file(entry.source) catch {
        _ => {
          println("读取记忆文件失败：\{entry.source}")
          continue
        }
      }
      let text = data.text() catch { _ => "" }
      let count = @memory.import_reme_json(
        db,
        bucket,
        text,
        source="migrate:" + entry.relative,
      ) catch {
        _ => -1
      }
      if count < 0 {
        println("导入记忆失败：\{entry.relative}")
      } else {
        memories = memories + count
      }
    }
  }
  db.close()
  println(
    "迁移完成：\{agent_dir}（文件 \{copied} 个，记忆文件 \{memory_files} 个，导入记忆 \{memories} 条）",
  )
  append_cli_audit(
    to,
    "migrate",
    audit_argv,
    true,
    detail="files=\{copied} memory_files=\{memory_files} memories=\{memories}",
  )
}

///|
/// `yanxin migrate --from <旧目录> --to <新数据目录> [--dry-run]`
async fn command_migrate(args : Array[String]) -> Unit {
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let to = match arg_value(args, "--to") {
    Some(value) => value
    None => dirs.root
  }
  let from = match arg_value(args, "--from") {
    Some(value) => value
    None => {
      println("migrate 需要 --from <旧研心目录>")
      append_cli_audit(to, "migrate", args, false, detail="缺少 --from")
      @env.exit(2)
    }
  }
  if !@fs.exists(from) {
    println("旧目录不存在：\{from}")
    append_cli_audit(to, "migrate", args, false, detail="旧目录不存在：\{from}")
    @env.exit(1)
  }
  let dry_run = has_flag(args, "--dry-run")
  let entries = plan_migration(from, to)
  let unmapped = list_unmapped(from)
  print_migration_report(from, to, dry_run, entries, unmapped)
  if dry_run {
    append_cli_audit(
      to, "migrate", args, true, detail="dry_run entries=\{entries.length().to_string()}",
    )
    return
  }
  apply_migration(to, entries, audit_argv=args)
}
