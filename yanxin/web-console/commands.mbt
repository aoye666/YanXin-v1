///|
/// Slash 命令系统：Runtime 的确定性控制接口，不是小研的人格能力。
///
/// 命令在渠道入口被拦截，直接由运行时执行并被动回复：
/// 不进入 Agent 循环、不写 `messages`、不产生 `llm_usage`（`/compact` 是唯一例外）。
/// 权限边界：全部命令仅主人私聊可用；群聊恒只读，非主人私聊与群聊统一回同一提示。

///|
/// 命令执行上下文。与具体渠道解耦，QQ 之外的渠道也能复用。
pub struct CommandContext {
  app : ConsoleApp
  db : @storage.Db
  /// 渠道账号 id（用于偏好键隔离）。
  account_id : String
  /// 渠道名（`qq-official` / `web` / …）。
  channel : String
  /// 对端标识（主人私聊为平台 user_id，群聊为 `group:<id>`）。
  peer : String
  agent_id : String
  /// 仅主人私聊为 true；群聊恒为 false。
  is_owner : Bool
  /// 当前上下文是否允许放开工具（主人私聊）。
  allow_tools : Bool
}

///|
pub fn CommandContext::new(
  app : ConsoleApp,
  account_id : String,
  channel : String,
  peer : String,
  agent_id : String,
  is_owner~ : Bool = false,
  allow_tools~ : Bool = false,
) -> CommandContext {
  {
    app,
    db: app.db,
    account_id,
    channel,
    peer,
    agent_id,
    is_owner,
    allow_tools,
  }
}

///|
/// 状态偏好键：`chat.<account_id>.<channel>.<peer_id>.<field>`。
pub fn CommandContext::pref_key(
  self : CommandContext,
  field : String,
) -> String {
  "chat." + self.account_id + "." + self.channel + "." + self.peer + "." + field
}

///|
/// 读取一个字段级偏好。
pub fn CommandContext::read_pref(
  self : CommandContext,
  field : String,
) -> String? {
  read_pref(self.db, self.pref_key(field))
}

///|
/// 写一个字段级偏好。
pub fn CommandContext::write_pref(
  self : CommandContext,
  field : String,
  value : String,
) -> Unit {
  write_pref(self.db, self.pref_key(field), value)
}

///|
/// 只清理指定字段，其余偏好原样保留。
pub fn CommandContext::clear_pref_fields(
  self : CommandContext,
  fields : Array[String],
) -> Unit {
  for field in fields {
    let key = self.pref_key(field)
    self.db.exec("DELETE FROM ui_prefs WHERE key = '" + escape_sql(key) + "'") catch {
      _ => ()
    }
  }
}

///|
/// 命令解析结果：命令名（小写，不含 `/`）与参数列表。
pub struct ParsedCommand {
  name : String
  args : Array[String]
}

///|
/// 判断一段原始消息是否是 slash 命令（不改写原文，群聊前缀会破坏 `/`）。
pub fn is_slash_command(text : String) -> Bool {
  text.trim().starts_with("/")
}

///|
/// 解析 slash 命令：按空白切词，命令名转小写；非命令返回 `None`。
pub fn parse_slash_command(text : String) -> ParsedCommand? {
  let raw = text.trim()
  if !raw.starts_with("/") {
    return None
  }
  let tokens : Array[String] = []
  let mut current = StringBuilder()
  let mut started = false
  for ch in raw {
    if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      if started {
        tokens.push(current.to_string())
        current = StringBuilder()
        started = false
      }
    } else {
      current.write_char(ch)
      started = true
    }
  }
  if started {
    tokens.push(current.to_string())
  }
  match tokens.get(0) {
    Some(first) =>
      Some({
        name: first[1:].to_owned().to_lower(),
        args: tokens[1:].to_owned(),
      })
    None => None
  }
}

///|
/// 仅主人私聊可执行全部命令；非主人私聊与群聊统一回同一提示。
pub fn command_permission_denied(ctx : CommandContext) -> Bool {
  !(ctx.is_owner &&
  !ctx.peer.starts_with("group:") &&
  !ctx.peer.starts_with("guest:"))
}

///|
/// 同 `(channel, peer)` 串行执行，避免并发命令互相踩状态。
let command_locks : Map[String, @async.Mutex] = Map([])

///|
fn command_lock_for(key : String) -> @async.Mutex {
  match command_locks.get(key) {
    Some(lock) => lock
    None => {
      let lock = @async.Mutex::Mutex()
      command_locks[key] = lock
      lock
    }
  }
}

///|
/// 截断到最多 `max_chars` 个字符，用于日志与错误文本限长。
pub fn clip_command_text(text : String, max_chars : Int32) -> String {
  if text.length() <= max_chars {
    text
  } else {
    text[:max_chars].to_owned() + "…"
  }
}

///|
/// 命令日志只记命令名、执行身份、结果与时间：不记参数、原始命令或对话内容。
async fn log_command(
  ctx : CommandContext,
  name : String,
  args : Array[String],
  result : String,
) -> Unit {
  let identity = if ctx.is_owner {
    "owner"
  } else if ctx.peer.starts_with("group:") {
    "group"
  } else {
    "guest"
  }
  // 结果文本可能回显用户输入（如非法的模型名），落盘前把参数抹掉。
  let mut safe = clip_command_text(result, 80)
  for arg in args {
    if arg.length() >= 3 {
      safe = safe.replace_all(old=arg, new="*")
    }
  }
  append_log(
    ctx.app.data_dir,
    "info",
    "command",
    "命令=\{clip_command_text(name, 32)} 身份=\{identity} 结果=\{safe}",
  ) catch {
    _ => ()
  }
}

///|
/// 帮助文本。
fn command_help() -> String {
  "可用命令（仅主人私聊）：\n" +
  "/help                  查看本帮助\n" +
  "/status                查看当前会话、模型、权限与工具状态\n" +
  "/new                   开启新会话\n" +
  "/clear                 清空当前会话历史\n" +
  "/reset                 清空历史并重置模型 / 温度 / 权限设置\n" +
  "/undo                  撤回上一轮对话\n" +
  "/sessions [n]          列出最近会话\n" +
  "/resume <session_id>   切换会话\n" +
  "/model [list|set <id>] 查看 / 切换模型\n" +
  "/models                列出可用模型（/model list 别名）\n" +
  "/temperature [值|reset] 查看 / 设置温度\n" +
  "/permissions [set <模式>] 查看 / 设置权限模式\n" +
  "/usage                 查看 token 用量\n" +
  "/tools                 列出可用工具\n" +
  "/skills                列出技能\n" +
  "/tasks [list|cancel <id>] 查看 / 取消任务\n" +
  "/cancel [id]           取消任务（/tasks cancel 别名，不能中断正在执行的对话）\n" +
  "/compact               压缩当前会话历史\n" +
  "\n" +
  "命令由运行时直接执行，不进入对话，不写历史、不产生模型用量（/compact 除外）。\n" +
  "清理会话历史不会删除长期记忆；/undo 不保证撤销已形成的记忆。"
}

///|
/// 执行一条 slash 命令并返回被动回复文本。
pub async fn execute_slash_command(
  ctx : CommandContext,
  raw : String,
) -> String {
  let parsed = match parse_slash_command(raw) {
    Some(value) => value
    None => return "无法识别命令，输入 /help 查看可用命令"
  }
  if command_permission_denied(ctx) {
    let reply = "该命令仅在主人私聊可用"
    log_command(ctx, parsed.name, parsed.args, reply)
    return reply
  }
  let lock = command_lock_for(ctx.channel + ":" + ctx.peer)
  lock.acquire()
  defer lock.release()
  let reply = dispatch_slash_command(ctx, parsed)
  log_command(ctx, parsed.name, parsed.args, reply)
  reply
}

///|
/// 命令分发（已通过权限校验与串行化）。
async fn dispatch_slash_command(
  ctx : CommandContext,
  parsed : ParsedCommand,
) -> String {
  match parsed.name {
    "help" => command_help()
    "status" => command_status(ctx)
    "new" => command_new(ctx)
    "clear" => command_clear(ctx)
    "reset" => command_reset(ctx)
    "undo" => command_undo(ctx)
    "sessions" => command_sessions(ctx, parsed.args)
    "resume" => command_resume(ctx, parsed.args)
    "model" => command_model(ctx, parsed.args)
    "models" => command_models(ctx)
    "temperature" => command_temperature(ctx, parsed.args)
    "permissions" => command_permissions(ctx, parsed.args)
    "usage" => command_usage(ctx)
    "tools" => command_tools(ctx)
    "skills" => command_skills(ctx)
    "tasks" => command_tasks(ctx, parsed.args)
    "cancel" => command_cancel(ctx, parsed.args)
    "compact" => command_compact(ctx)
    _ =>
      "未知命令：/" +
      clip_command_text(parsed.name, 32) +
      "，输入 /help 查看可用命令"
  }
}

///|
/// 当前会话状态快照（只读，不创建会话）。
async fn command_status(ctx : CommandContext) -> String {
  let session_text = match effective_session(ctx) {
    Some(value) => value.id()
    None => "未建立"
  }
  let model = match command_gateway(ctx) {
    Some(config) => {
      let (provider, name) = effective_model(ctx, config)
      if provider != "" {
        provider + "/" + name
      } else {
        "默认"
      }
    }
    None => "未配置"
  }
  let temperature = match ctx.read_pref("temperature") {
    Some(value) if value != "" => value
    _ => "跟随模型默认"
  }
  let approval = match ctx.read_pref("approval") {
    Some(value) if value != "" => value
    _ => "normal"
  }
  let tools = if ctx.allow_tools {
    "已启用（受审批门约束）"
  } else {
    "已禁用"
  }
  "状态\n" +
  "会话：\{session_text}\n" +
  "模型：\{model}\n" +
  "温度：\{temperature}\n" +
  "权限：\{approval}\n" +
  "工具：\{tools}"
}

///|
/// 当前生效会话：偏好里的 `session_id` 必须通过 `Session::find_owned` 归属校验；
/// 校验失败或未设置时，才按 `(agent_id, channel, peer_id, mode)` 四字段回退。
/// 严禁仅凭 session_id 或仅凭 peer_id 决定会话。
pub fn effective_session(ctx : CommandContext) -> @agent-engine.Session? {
  let preferred = match ctx.read_pref("session_id") {
    Some(value) if value != "" => Some(value)
    _ => None
  }
  match preferred {
    Some(id) => {
      let owned = @agent-engine.Session::find_owned(
        ctx.db,
        ctx.agent_id,
        ctx.channel,
        ctx.peer,
        "companion",
        id,
      ) catch {
        _ => None
      }
      match owned {
        Some(value) => Some(value)
        None => find_peer_session(ctx)
      }
    }
    None => find_peer_session(ctx)
  }
}

///|
fn find_peer_session(ctx : CommandContext) -> @agent-engine.Session? {
  @agent-engine.Session::find_by_peer(
    ctx.db,
    ctx.agent_id,
    ctx.channel,
    ctx.peer,
    "companion",
  ) catch {
    _ => None
  }
}

///|
/// 当前生效会话 id（空串表示尚未建立）。普通对话也走这里，
/// 这样 `/new` 与 `/resume` 切换的会话对下一轮消息真实生效。
pub fn effective_session_id(ctx : CommandContext) -> String {
  match effective_session(ctx) {
    Some(value) => value.id()
    None => ""
  }
}

///|
/// 事务内删除消息：`from_seq` 为 `None` 时清空该会话全部消息。
fn delete_messages(
  db : @storage.Db,
  session_id : String,
  from_seq~ : Int32? = None,
) -> Bool {
  let sid = escape_sql(session_id)
  let sql = match from_seq {
    Some(seq) =>
      "DELETE FROM messages WHERE session_id = '" +
      sid +
      "' AND seq >= " +
      seq.to_string()
    None => "DELETE FROM messages WHERE session_id = '" + sid + "'"
  }
  db.begin() catch {
    _ => return false
  }
  let failed = Ref(false)
  db.exec(sql) catch {
    _ => failed.val = true
  }
  if failed.val {
    db.rollback() catch {
      _ => ()
    }
    return false
  }
  db.commit() catch {
    _ => {
      db.rollback() catch {
        _ => ()
      }
      return false
    }
  }
  true
}

///|
/// `/new`：新建一条独立会话线，只更新 `session_id`，保留 model / temperature / approval。
fn command_new(ctx : CommandContext) -> String {
  let session = @agent-engine.Session::create_new(
    ctx.db,
    ctx.agent_id,
    ctx.channel,
    ctx.peer,
    "companion",
  ) catch {
    _ => return "新建会话失败"
  }
  ctx.write_pref("session_id", session.id())
  "已开启新会话：\{session.id()}"
}

///|
/// `/clear`：清空当前会话历史，全部状态偏好原样保留。
fn command_clear(ctx : CommandContext) -> String {
  let session = match effective_session(ctx) {
    Some(value) => value
    None => return "当前没有会话"
  }
  if !delete_messages(ctx.db, session.id()) {
    return "清空历史失败"
  }
  "已清空当前会话历史（长期记忆不受影响）"
}

///|
/// `/reset`：清空历史并重置 model / temperature / approval，保留 `session_id`。
fn command_reset(ctx : CommandContext) -> String {
  match effective_session(ctx) {
    Some(session) =>
      if !delete_messages(ctx.db, session.id()) {
        return "清空历史失败"
      }
    None => ()
  }
  ctx.clear_pref_fields(["model", "temperature", "approval"])
  "已清空历史并重置模型 / 温度 / 权限设置（长期记忆不受影响）"
}

///|
/// `/undo`：定位最后一个 `role='user'` 的消息，事务内删除它到末尾的全部消息
/// （含 assistant / tool 消息与失败请求留下的半截记录）。
fn command_undo(ctx : CommandContext) -> String {
  let session = match effective_session(ctx) {
    Some(value) => value
    None => return "没有可撤回的对话"
  }
  let sid = escape_sql(session.id())
  let sql = "SELECT MAX(seq) FROM messages WHERE session_id = '" +
    sid +
    "' AND role = 'user'"
  let last_user = ctx.db.query_int(sql) catch { _ => return "撤回失败" }
  let seq = match last_user {
    Some(value) => value
    None => return "没有可撤回的对话"
  }
  if !delete_messages(ctx.db, session.id(), from_seq=Some(seq.to_int())) {
    return "撤回失败"
  }
  "已撤回上一轮对话（长期记忆与已形成的记忆不受影响）"
}

///|
/// 解析数量参数（`1..=max`），非法值回退默认值。
fn parse_limit_arg(args : Array[String], default : Int32, max : Int32) -> Int32 {
  match args.get(0) {
    Some(text) => {
      let parsed = @string.parse_int64(text) catch { _ => 0L }
      let value = parsed.to_int()
      if value < 1 || value > max {
        default
      } else {
        value
      }
    }
    None => default
  }
}

///|
/// `/sessions [n]`：列出当前 `(agent_id, channel, peer_id)` 的会话，标记当前会话。
fn command_sessions(ctx : CommandContext, args : Array[String]) -> String {
  let limit = parse_limit_arg(args, 10, 50)
  let channel = escape_sql(ctx.channel)
  let peer = escape_sql(ctx.peer)
  let agent = escape_sql(ctx.agent_id)
  let sql = "SELECT id, strftime('%Y-%m-%d %H:%M', updated_at / 1000, 'unixepoch')" +
    " FROM sessions WHERE agent_id = '" +
    agent +
    "' AND channel = '" +
    channel +
    "' AND peer_id = '" +
    peer +
    "' ORDER BY updated_at DESC LIMIT " +
    limit.to_string()
  let rows = ctx.db.query_rows(sql) catch { _ => return "查询会话失败" }
  if rows.length() == 0 {
    return "暂无会话"
  }
  let current = effective_session_id(ctx)
  let out = StringBuilder()
  out.write_string("会话（最近 \{rows.length()} 条）：\n")
  for row in rows {
    let id = row.get_text(0)
    let mark = if id == current { "（当前）" } else { "" }
    out.write_string("- \{id}\{mark} · \{row.get_text(1)}\n")
  }
  out.to_string().trim().to_owned()
}

///|
/// `/resume <session_id>`：必须归属校验通过才切换，其余偏好字段保留。
fn command_resume(ctx : CommandContext, args : Array[String]) -> String {
  let id = match args.get(0) {
    Some(value) => value.trim().to_owned()
    None => return "用法：/resume <session_id>（可用 /sessions 查看）"
  }
  if id == "" {
    return "用法：/resume <session_id>"
  }
  let owned = @agent-engine.Session::find_owned(
    ctx.db,
    ctx.agent_id,
    ctx.channel,
    ctx.peer,
    "companion",
    id,
  ) catch {
    _ => return "切换会话失败"
  }
  match owned {
    Some(value) => {
      ctx.write_pref("session_id", value.id())
      "已切换会话：\{value.id()}"
    }
    None => "会话不存在或不属于当前对话"
  }
}

///|
/// 读取网关配置，失败按「未配置」处理。
async fn command_gateway(ctx : CommandContext) -> @llm-gateway.GatewayConfig? {
  load_gateway(ctx.app.data_dir) catch {
    _ => None
  }
}

///|
/// 把 `provider/model` 拆成两段；缺一段或多余斜杠都视为非法。
fn split_model_id(text : String) -> (String, String)? {
  let index = match text.find("/") {
    Some(value) => value
    None => return None
  }
  let provider = text[:index].to_owned()
  let model = text[index + 1:].to_owned()
  if provider == "" || model == "" || model.contains("/") {
    return None
  }
  Some((provider, model))
}

///|
/// 列出配置里的全部可用模型（`provider/model`）。
pub fn available_models(config : @llm-gateway.GatewayConfig) -> Array[String] {
  let out : Array[String] = []
  for provider in config.providers {
    for model in provider.models {
      out.push(provider.name + "/" + model)
    }
  }
  out
}

///|
/// 当前生效模型：偏好里的 `provider/model` 必须在配置中真实存在，
/// 否则回退到默认（第一个上游的第一个模型）。
pub fn effective_model(
  ctx : CommandContext,
  config : @llm-gateway.GatewayConfig,
) -> (String, String) {
  let preferred = match ctx.read_pref("model") {
    Some(value) if value != "" => value
    _ => ""
  }
  if preferred != "" {
    match split_model_id(preferred) {
      Some((provider, model)) => {
        let item = @llm-gateway.find_provider(config, provider) catch {
          _ => return pick_default_model(config)
        }
        if item.models.contains(model) {
          (provider, model)
        } else {
          pick_default_model(config)
        }
      }
      None => pick_default_model(config)
    }
  } else {
    pick_default_model(config)
  }
}

///|
/// 解析并校验温度：有限数、`[0, 2]`。
fn parse_temperature(text : String) -> Double? {
  let trimmed = text.trim()
  if trimmed == "" {
    return None
  }
  let value = @string.parse_double(trimmed) catch { _ => return None }
  if !value.is_finite() || value < 0.0 || value > 2.0 {
    return None
  }
  Some(value)
}

///|
/// 当前生效温度；`None` 表示完全不传 temperature 参数。
pub fn effective_temperature(ctx : CommandContext) -> Double? {
  match ctx.read_pref("temperature") {
    Some(value) => parse_temperature(value)
    None => None
  }
}

///|
/// 当前生效的审批门模式；非法值回落 `Normal`。
pub fn effective_approval_mode(
  ctx : CommandContext,
) -> @agent-engine.ApprovalMode {
  match ctx.read_pref("approval") {
    Some(value) =>
      match @agent-engine.parse_command("/" + value) {
        Some(mode) => mode
        None => @agent-engine.Normal
      }
    None => @agent-engine.Normal
  }
}

///|
/// `/models`：列出可用模型。
async fn command_models(ctx : CommandContext) -> String {
  let config = match command_gateway(ctx) {
    Some(value) => value
    None => return "未配置上游模型"
  }
  let models = available_models(config)
  if models.length() == 0 {
    return "未配置可用模型"
  }
  let (current_provider, current_model) = effective_model(ctx, config)
  let current = current_provider + "/" + current_model
  let out = StringBuilder()
  out.write_string("可用模型：\n")
  for item in models {
    let mark = if item == current { "（当前）" } else { "" }
    out.write_string("- \{item}\{mark}\n")
  }
  out.to_string().trim().to_owned()
}

///|
/// `/model [list|set <provider/model>]`。
async fn command_model(ctx : CommandContext, args : Array[String]) -> String {
  let config = match command_gateway(ctx) {
    Some(value) => value
    None => return "未配置上游模型"
  }
  match args.get(0) {
    Some("list") | Some("ls") => command_models(ctx)
    Some("set") => {
      let id = match args.get(1) {
        Some(value) => value.trim().to_owned()
        None => return "用法：/model set <provider/model>"
      }
      match split_model_id(id) {
        Some((provider, model)) => {
          let found : @llm-gateway.ProviderConfig? = Some(
            @llm-gateway.find_provider(config, provider),
          ) catch {
            _ => None
          }
          match found {
            Some(item) =>
              if item.models.contains(model) {
                ctx.write_pref("model", id)
                "已切换模型：\{id}（对下一轮对话生效）"
              } else {
                "模型不存在：\{id}（用 /models 查看可用模型）"
              }
            None =>
              "上游不存在：\{provider}（用 /models 查看可用模型）"
          }
        }
        None => "用法：/model set <provider/model>"
      }
    }
    Some(other) =>
      "未知子命令：/" +
      clip_command_text(other, 32) +
      "，用法：/model [list|set <provider/model>]"
    None => {
      let (provider, model) = effective_model(ctx, config)
      "当前模型：\{provider}/\{model}\n用 /models 查看全部，/model set <provider/model> 切换"
    }
  }
}

///|
/// `/temperature [值|reset]`。
async fn command_temperature(
  ctx : CommandContext,
  args : Array[String],
) -> String {
  match args.get(0) {
    Some("reset") => {
      ctx.clear_pref_fields(["temperature"])
      "已重置温度：跟随模型默认"
    }
    Some(raw) => {
      let config = match command_gateway(ctx) {
        Some(value) => value
        None => return "未配置上游，无法设置温度"
      }
      if config.providers.length() == 0 {
        return "未配置上游，无法设置温度"
      }
      // 所有已支持协议（openai / openai-responses / anthropic / google）
      // 都支持 temperature；这里确认上游协议可解析，未知协议拒绝设置。
      for provider in config.providers {
        let _protocol = @llm-gateway.Protocol::parse(provider.protocol)
      }
      let value = match parse_temperature(raw) {
        Some(v) => v
        None =>
          return "温度须为 0 到 2 之间的有限数字，或用 /temperature reset 恢复默认"
      }
      ctx.write_pref("temperature", value.to_string())
      "已设置温度：\{value.to_string()}（对下一轮对话生效）"
    }
    None =>
      match ctx.read_pref("temperature") {
        Some(value) if value != "" => "当前温度：\{value}"
        _ => "当前温度：跟随模型默认"
      }
  }
}

///|
/// `/permissions [set <normal|plan|approval|deny>]`。
fn command_permissions(ctx : CommandContext, args : Array[String]) -> String {
  match args.get(0) {
    Some("set") => {
      let mode = match args.get(1) {
        Some(value) => value.trim().to_owned().to_lower()
        None => return "用法：/permissions set normal|plan|approval|deny"
      }
      match @agent-engine.parse_command("/" + mode) {
        Some(parsed) => {
          ctx.write_pref("approval", mode)
          "已切换权限模式：\{mode}（对下一轮对话生效）"
        }
        None =>
          "未知权限模式：\{clip_command_text(mode, 32)}；可选 normal / plan / approval / deny"
      }
    }
    Some(other) =>
      "未知子命令：/" +
      clip_command_text(other, 32) +
      "，用法：/permissions [set <模式>]"
    None => {
      let current = match ctx.read_pref("approval") {
        Some(value) if value != "" => value
        _ => "normal"
      }
      "当前权限模式：\{current}\n" +
      "normal：读 / 写直接放行，危险操作需批准\n" +
      "plan：仅读放行，写与危险操作需批准（计划待批准）\n" +
      "approval：仅读放行，写与危险操作需批准\n" +
      "deny：仅读放行，写与危险操作直接拒绝\n" +
      "用法：/permissions set normal|plan|approval|deny"
    }
  }
}

///|
/// `/usage`：区分普通对话与 `/compact` 压缩用量。
fn command_usage(ctx : CommandContext) -> String {
  let agent = escape_sql(ctx.agent_id)
  let chat_where = "WHERE agent_id = '" + agent + "' AND task_id = ''"
  let compact_where = "WHERE agent_id = '" +
    agent +
    "' AND task_id = 'slash:compact'"
  let chat = @llm-gateway.summarize_usage(ctx.db, where_clause=chat_where) catch {
    _ => (0L, 0L, 0L)
  }
  let compact = @llm-gateway.summarize_usage(ctx.db, where_clause=compact_where) catch {
    _ => (0L, 0L, 0L)
  }
  "用量（按请求的 agent 统计）\n" +
  "普通对话：\{chat.0} 次，输入 \{chat.1} / 输出 \{chat.2} tokens\n" +
  "压缩摘要：\{compact.0} 次，输入 \{compact.1} / 输出 \{compact.2} tokens\n" +
  "合计：\{chat.0 + compact.0} 次，输入 \{chat.1 + compact.1} / 输出 \{chat.2 + compact.2} tokens"
}

///|
/// `/tools`：列出当前主人私聊可用的内置工具及风险等级。
async fn command_tools(ctx : CommandContext) -> String {
  let warnings : Array[String] = []
  let tools = build_builtin_tools(ctx.app, warnings, agent_id=ctx.agent_id)
  if tools.is_empty() {
    return "当前无可用工具" +
      (if warnings.length() > 0 { "：" + warnings[0] } else { "" })
  }
  let names : Array[String] = []
  for name, _tool in tools {
    names.push(name)
  }
  names.sort()
  let out = StringBuilder()
  out.write_string("可用工具（受权限模式约束）：\n")
  for name in names {
    match tools.get(name) {
      Some(tool) => out.write_string("- \{name} [\{tool.risk().to_string()}]\n")
      None => ()
    }
  }
  out.to_string().trim().to_owned()
}

///|
/// `/skills`：列出数据目录 `skills/` 下的技能（含 SKILL.md 的子目录或 md 文件）。
async fn command_skills(ctx : CommandContext) -> String {
  let dir = ctx.app.data_dir + "/skills"
  let exists = @fs.exists(dir) catch { _ => false }
  if !exists {
    return "暂无技能（技能目录：\{dir}）"
  }
  let opened = @fs.opendir(dir) catch {
    _ => return "暂无技能（技能目录：\{dir}）"
  }
  defer opened.close()
  let entries = opened.read_all(include_hidden=false, include_special=false) catch {
    _ => []
  }
  entries.sort()
  let names : Array[String] = []
  for entry in entries {
    let path = dir + "/" + entry
    let has_skill = @fs.exists(path + "/SKILL.md") catch { _ => false }
    if has_skill || entry.ends_with(".md") {
      names.push(entry)
    }
  }
  if names.length() == 0 {
    return "暂无技能（技能目录：\{dir}）"
  }
  let out = StringBuilder()
  out.write_string("技能（\{names.length()} 个）：\n")
  for name in names {
    out.write_string("- \{name}\n")
  }
  out.to_string().trim().to_owned()
}

///|
/// 查询当前 agent 的任务列表（不跨 agent）。
fn command_task_list(ctx : CommandContext, args : Array[String]) -> String {
  let limit = parse_limit_arg(args, 20, 50)
  let agent = escape_sql(ctx.agent_id)
  let channel = escape_sql(ctx.channel)
  let peer = escape_sql(ctx.peer)
  let sql = "SELECT id, title, state FROM tasks WHERE agent_id = '" +
    agent +
    "' AND (session_id IS NULL OR session_id IN (" +
    "SELECT id FROM sessions WHERE agent_id = '" +
    agent +
    "' AND channel = '" +
    channel +
    "' AND peer_id = '" +
    peer +
    "' AND mode = 'companion'))" +
    " ORDER BY updated_at DESC LIMIT " +
    limit.to_string()
  let rows = ctx.db.query_rows(sql) catch { _ => return "查询任务失败" }
  if rows.length() == 0 {
    return "暂无任务"
  }
  let out = StringBuilder()
  out.write_string("任务（最近 \{rows.length()} 条）：\n")
  for row in rows {
    out.write_string(
      "- \{row.get_text(0)} [\{row.get_text(2)}] \{row.get_text(1)}\n",
    )
  }
  out.to_string().trim().to_owned()
}

///|
/// 取消一个任务：校验 agent 与会话归属后走 `Task::cancel`。
/// 注意这只是把任务状态改为 cancelled，不会中断正在执行的对话循环。
fn command_cancel_task(ctx : CommandContext, args : Array[String]) -> String {
  let id = match args.get(0) {
    Some(value) => value.trim().to_owned()
    None =>
      return "用法：/cancel <task_id>（不能中断正在执行的对话）"
  }
  if id == "" {
    return "用法：/cancel <task_id>（不能中断正在执行的对话）"
  }
  let task = @agent-engine.Task::find(ctx.db, id) catch {
    _ => return "取消任务失败"
  }
  let task = match task {
    Some(value) => value
    None => return "任务不存在或不属于当前对话"
  }
  if task.agent_id() != ctx.agent_id {
    return "任务不存在或不属于当前对话"
  }
  match task.session_id() {
    Some(session_id) => {
      let owned = @agent-engine.Session::find_owned(
        ctx.db,
        ctx.agent_id,
        ctx.channel,
        ctx.peer,
        "companion",
        session_id,
      ) catch {
        _ => None
      }
      if owned.is_none() {
        return "任务不存在或不属于当前对话"
      }
    }
    None => ()
  }
  let previous = @agent-engine.Task::cancel(ctx.db, id) catch {
    _ => return "任务已终止或取消失败"
  }
  "已取消任务：\{id}（原状态 \{previous.to_string()}，不会中断正在执行的对话）"
}

///|
/// `/tasks [list|cancel <id>]`。
fn command_tasks(ctx : CommandContext, args : Array[String]) -> String {
  match args.get(0) {
    Some("cancel") => command_cancel_task(ctx, args[1:].to_owned())
    Some("list") | Some("ls") => command_task_list(ctx, args[1:].to_owned())
    Some(other) =>
      "未知子命令：/" +
      clip_command_text(other, 32) +
      "，用法：/tasks [list|cancel <id>]"
    None => command_task_list(ctx, [])
  }
}

///|
/// `/cancel <id>`：`/tasks cancel <id>` 的别名。
fn command_cancel(ctx : CommandContext, args : Array[String]) -> String {
  command_cancel_task(ctx, args)
}

///|
/// 压缩摘要的用量记账：固定 `task_id = 'slash:compact'`，
/// 与 `/usage` 的普通对话用量区分开。
fn record_compact_usage(
  ctx : CommandContext,
  provider : String,
  model : String,
  input_tokens : Int32,
  output_tokens : Int32,
  started_ms : UInt64,
  status : String,
  error_code : String,
) -> Unit {
  let finished = @env.now()
  let duration = if finished > started_ms {
    (finished - started_ms).to_int()
  } else {
    0
  }
  @llm-gateway.record_usage(ctx.db, {
    at_ms: started_ms.reinterpret_as_int64(),
    agent_id: ctx.agent_id,
    task_id: "slash:compact",
    provider,
    model,
    input_tokens,
    output_tokens,
    duration_ms: duration,
    status,
    error_code,
  }) catch {
    _ => ()
  }
}

///|
/// 从 messages 表读取会话历史（最多 200 条），供摘要输入。
fn compact_history(
  db : @storage.Db,
  session_id : String,
) -> Array[(Int32, @agent-engine.Message)] {
  let sid = escape_sql(session_id)
  let sql = "SELECT seq, role, content, tool_calls_json, tool_results_json, tokens" +
    " FROM messages WHERE session_id = '" +
    sid +
    "' ORDER BY seq ASC LIMIT 200"
  let rows = db.query_rows(sql) catch { _ => return [] }
  let out : Array[(Int32, @agent-engine.Message)] = []
  for row in rows {
    let seq = row.get_int(0).to_int()
    let role = @agent-engine.Role::from_string(row.get_text(1)) catch {
      _ => @agent-engine.Role::User
    }
    let mut message = @agent-engine.Message::new(role, row.get_text(2))
    let calls = @json.parse(row.get_text(3)) catch { _ => Json::null() }
    let results = @json.parse(row.get_text(4)) catch { _ => Json::null() }
    match calls {
      Array(items) => message = message.with_tool_calls(items)
      _ => ()
    }
    match results {
      Array(items) => message = message.with_tool_results(items)
      _ => ()
    }
    message = message.with_tokens(row.get_int(5).to_int())
    out.push((seq, message))
  }
  out
}

///|
/// `/compact`：唯一允许调用 LLM 的例外命令。
///
/// 先同步生成摘要，再在一个事务里删除旧消息、写回摘要 system 消息并落压缩记录；
/// 摘要失败或超时时旧历史完全不动。用量记到 `task_id='slash:compact'`。
/// 同 `(channel, peer)` 的串行化由 `execute_slash_command` 的互斥锁保证。
async fn command_compact(ctx : CommandContext) -> String {
  let session = match effective_session(ctx) {
    Some(value) => value
    None => return "当前没有会话可压缩"
  }
  let config = match command_gateway(ctx) {
    Some(value) => value
    None => return "未配置上游模型，无法压缩"
  }
  let (provider, model) = effective_model(ctx, config)
  if provider == "" || model == "" {
    return "未配置上游模型，无法压缩"
  }
  let history = compact_history(ctx.db, session.id())
  let keep = 6
  if history.length() <= keep {
    return "历史太短，无需压缩"
  }
  let split = history.length() - keep
  let old_range = history[:split].to_owned()
  let from_seq = old_range[0].0
  let to_seq = old_range[old_range.length() - 1].0
  let old_messages : Array[@agent-engine.Message] = []
  for (_seq, message) in old_range {
    old_messages.push(message)
  }
  // 与 chat.mbt 一致：先把各上游的 key 解析进表，同步闭包只查表。
  let keys : Map[String, String] = Map([])
  for item in config.providers {
    let secret = lookup_api_key(ctx.app.data_dir, item.key_ref) catch {
      _ => ""
    }
    keys[item.key_ref] = secret
  }
  let key_lookup = fn(reference : String) -> String {
    match keys.get(reference) {
      Some(value) => value
      None => ""
    }
  }
  let timeout = if config.governance.timeout_ms > 20_000 {
    20_000
  } else {
    config.governance.timeout_ms
  }
  let started = @env.now()
  let summary : String? = @async.with_timeout_opt(timeout, () => {
    @agent-engine.Compression::summarize(
      config,
      key_lookup,
      old_messages,
      provider_name=provider,
      model_name=model,
      max_chars=8_000,
    )
  }) catch {
    _ => None
  }
  let summary = match summary {
    Some(text) if text != "" => text
    _ => {
      record_compact_usage(
        ctx, provider, model, 0, 0, started, "error", "compact_failed",
      )
      return "压缩失败，原有历史未改动"
    }
  }
  let input_tokens = @llm-gateway.estimate_tokens(
    @agent-engine.summarize_transcript(old_messages, max_chars=8_000),
  )
  let output_tokens = @llm-gateway.estimate_tokens(summary)
  let sid = escape_sql(session.id())
  ctx.db.begin() catch {
    _ => {
      record_compact_usage(
        ctx, provider, model, 0, 0, started, "error", "compact_tx_failed",
      )
      return "压缩失败，原有历史未改动"
    }
  }
  let failed = Ref(false)
  ctx.db.exec(
    "DELETE FROM messages WHERE session_id = '" +
    sid +
    "' AND seq <= " +
    to_seq.to_string(),
  ) catch {
    _ => failed.val = true
  }
  let mut next_seq = 1
  if !failed.val {
    let max_seq = ctx.db.query_int(
      "SELECT COALESCE(MAX(seq), 0) FROM messages WHERE session_id = '" +
      sid +
      "'",
    ) catch {
      _ => None
    }
    next_seq = match max_seq {
      Some(value) => value.to_int() + 1
      None => 1
    }
    ctx.db.exec(
      "INSERT INTO messages (session_id, seq, role, content, tokens, created_at) VALUES ('" +
      sid +
      "', " +
      next_seq.to_string() +
      ", 'system', '" +
      escape_sql(summary) +
      "', " +
      output_tokens.to_string() +
      ", " +
      @env.now().to_string() +
      ")",
    ) catch {
      _ => failed.val = true
    }
  }
  if !failed.val {
    let recorded : @agent-engine.Compression? = Some(
      @agent-engine.Compression::record(
        ctx.db,
        session.id(),
        from_seq,
        to_seq,
        summary,
        input_tokens,
        output_tokens,
      ),
    ) catch {
      _ => None
    }
    if recorded.is_none() {
      failed.val = true
    }
  }
  if failed.val {
    ctx.db.rollback() catch {
      _ => ()
    }
    record_compact_usage(
      ctx, provider, model, 0, 0, started, "error", "compact_tx_failed",
    )
    return "压缩失败，原有历史未改动"
  }
  ctx.db.commit() catch {
    _ => {
      ctx.db.rollback() catch {
        _ => ()
      }
      record_compact_usage(
        ctx, provider, model, 0, 0, started, "error", "compact_tx_failed",
      )
      return "压缩失败，原有历史未改动"
    }
  }
  record_compact_usage(
    ctx, provider, model, input_tokens, output_tokens, started, "ok", "",
  )
  "已压缩 \{old_messages.length()} 条历史消息（保留最近 \{keep} 条），摘要约 \{output_tokens} tokens"
}
