///|
/// 上游（provider）管理：读写 `<data-dir>/config.yml` 的 `llm.providers`。
///
/// 为什么落在 config.yml 而不是新表：
/// `yanxin gateway` 启动时只读这份配置（`@llm-gateway.parse_gateway_config`），
/// 控制台写进数据库的话网关根本看不到。写配置 = 一次真实的配置变更，
/// 所以每次写完都**立刻用网关自己的解析器回读校验**，校验不过就不落盘。
///
/// 说明：这里只存 `key_ref`（vault 引用名），不存明文密钥——网关那边
/// `validate_references` 和 `parse_gateway_config` 都会拒绝看起来像密钥的值。
pub struct ProviderView {
  name : String
  base_url : String
  key_ref : String
  models : Array[String]
  has_key : Bool
  protocol : String
}

///|
pub fn ProviderView::to_json(self : ProviderView) -> Json {
  let models : Array[Json] = []
  for model in self.models {
    models.push(Json::string(model))
  }
  Json::object({
    "name": Json::string(self.name),
    "base_url": Json::string(self.base_url),
    "key_ref": Json::string(self.key_ref),
    "models": Json::array(models),
    "has_key": Json::boolean(self.has_key),
    "protocol": Json::string(self.protocol),
  })
}

///|
/// 资源配置结果（错误当值返回，避免 async 边界上的错误类型冲突）。
pub(all) enum ConfigResult {
  ConfigOk(Json)
  ConfigErr(String)
}

///|
fn config_path(data_dir : String) -> String {
  data_dir + "/config.yml"
}

///|
/// 读配置；文件不存在时给一份最小可用骨架。
///
/// 骨架里 `llm.providers: []` + `llm.models: {}` 是**必须**的：
/// 网关解析器要求这两个键存在，否则报「缺少字段」。
async fn load_root(data_dir : String) -> Json {
  let path = config_path(data_dir)
  let exists = @fs.exists(path) catch { _ => false }
  if !exists {
    return default_root()
  }
  @config.load_yaml_file(path) catch {
    _ => default_root()
  }
}

///|
fn default_root() -> Json {
  Json::object({
    "log_level": Json::string("info"),
    "llm": Json::object({
      "providers": Json::array([]),
      "models": Json::object(Map([])),
      "governance": Json::object(Map([])),
    }),
    "gateway": Json::object({
      "host": Json::string("127.0.0.1"),
      "port": Json::number(38100.0),
    }),
  })
}

///|
/// 取 `llm` 子对象；缺失时补上骨架。
fn ensure_llm(root : Json) -> Map[String, Json] {
  let map = match root {
    Object(inner) => inner
    _ => Map([])
  }
  let llm = match map.get("llm") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  if llm.get("providers") is None {
    llm["providers"] = Json::array([])
  }
  if llm.get("models") is None {
    llm["models"] = Json::object(Map([]))
  }
  map["llm"] = Json::object(llm)
  llm
}

///|
/// 列出已配置的上游。
pub async fn list_providers(data_dir : String) -> Array[ProviderView] {
  let root = load_root(data_dir)
  let map = match root {
    Object(inner) => inner
    _ => return []
  }
  let llm = match map.get("llm") {
    Some(Object(inner)) => inner
    _ => return []
  }
  let items = match llm.get("providers") {
    Some(Array(list)) => list
    _ => return []
  }
  let out : Array[ProviderView] = []
  for item in items {
    match item {
      Object(fields) => {
        let name = text_of(fields, "name")
        let models : Array[String] = []
        match fields.get("models") {
          Some(Array(list)) =>
            for model in list {
              match model {
                String(value) => models.push(value)
                _ => ()
              }
            }
          _ => ()
        }
        let key_ref = text_of(fields, "key_ref")
        let has_key = has_api_key(data_dir, key_ref) catch { _ => false }
        let protocol = match text_of(fields, "protocol") {
          "" => "openai"
          value => value
        }
        out.push({
          name,
          base_url: text_of(fields, "base_url"),
          key_ref,
          models,
          has_key,
          protocol,
        })
      }
      _ => ()
    }
  }
  out
}

///|
fn text_of(map : Map[String, Json], key : String) -> String {
  match map.get(key) {
    Some(String(value)) => value
    _ => ""
  }
}

///|
/// 新增/更新一个上游；`models` 以逗号分隔的字符串传进来。
///
/// 写完立刻用 `@llm-gateway.parse_gateway_config` 回读，校验失败就不写盘。
pub async fn save_provider(
  data_dir : String,
  name : String,
  base_url : String,
  key_ref : String,
  models_text : String,
  api_key~ : String = "",
  protocol~ : String = "openai",
) -> ConfigResult {
  guard name != "" else { return ConfigErr("provider 名称不能为空") }
  guard base_url != "" else { return ConfigErr("base_url 不能为空") }
  // key_ref 只是内部引用名：用户不填就按上游名自动生成，
  // 页面上根本不需要暴露这个概念。
  let reference = if key_ref == "" { name + "_key" } else { key_ref }
  // API Key 直接粘贴 → 加密进 vault；config.yml 只留引用名。
  if api_key != "" {
    let stored = store_api_key(data_dir, reference, api_key) catch {
      _ => false
    }
    if !stored {
      return ConfigErr("API Key 加密保存失败")
    }
  } else {
    let existing_key = lookup_api_key(data_dir, reference) catch { _ => "" }
    if existing_key == "" {
      return ConfigErr(
        "请填写 API Key（保存后加密存储，不会明文落盘）",
      )
    }
  }
  let models : Array[Json] = []
  for part in models_text.split(",") {
    let item = part.trim()
    if item != "" {
      models.push(Json::string(item.to_owned()))
    }
  }
  guard models.length() > 0 else {
    return ConfigErr("至少填一个模型名（逗号分隔）")
  }
  let root = load_root(data_dir)
  let llm = ensure_llm(root)
  // 收集现有条目，替换同名项
  let existing = match llm.get("providers") {
    Some(Array(list)) => list
    _ => []
  }
  let next : Array[Json] = []
  for item in existing {
    let item_name = match item {
      Object(fields) => text_of(fields, "name")
      _ => ""
    }
    if item_name != name {
      next.push(item)
    }
  }
  let proto = if protocol == "" { "openai" } else { protocol }
  guard @llm-gateway.is_known_protocol(proto) else {
    return ConfigErr(
      "未知协议：" +
      proto +
      "（可选 openai / openai-responses / anthropic / google）",
    )
  }
  // 别名归一成规范名（gemini→google 等），配置里只存规范名。
  let proto = @llm-gateway.Protocol::name(@llm-gateway.Protocol::parse(proto))
  next.push(
    Json::object({
      "name": Json::string(name),
      "base_url": Json::string(base_url),
      "key_ref": Json::string(reference),
      "models": Json::array(models),
      "protocol": Json::string(proto),
    }),
  )
  llm["providers"] = Json::array(next)
  // 对话默认走名为 default 的模型别名（LoopConfig::new("default")）。
  // 没有别名时 chat 必然 unknown_model，所以保存上游时顺手补一个，
  // 指向这个上游的第一个模型；已有 default 别名则不动。
  let models_map = match llm.get("models") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  let first_model = match models[0] {
    String(text) => text
    _ => ""
  }
  if models_map.get("default") is None {
    models_map["default"] = Json::array([
      Json::object({
        "provider": Json::string(name),
        "model": Json::string(first_model),
      }),
    ])
    llm["models"] = Json::object(models_map)
  } else {
    // 编辑上游时会增删模型：别名里指向「已被删掉的模型」的候选要改到当前
    // 第一个模型，否则 default 别名会继续指向一个不存在的上游模型。
    let new_models : Map[String, Unit] = Map([])
    for model in models {
      match model {
        String(text) => new_models[text] = ()
        _ => ()
      }
    }
    let rewritten : Map[String, Json] = Map([])
    let mut changed = false
    for alias_name, value in models_map {
      let candidates = match value {
        Array(items) => items
        _ => []
      }
      let fixed : Array[Json] = []
      for candidate in candidates {
        let fields = match candidate {
          Object(inner) => inner
          _ => Map([])
        }
        let provider_name = text_of(fields, "provider")
        let model_name = text_of(fields, "model")
        if provider_name == name && new_models.get(model_name) is None {
          fixed.push(
            Json::object({
              "provider": Json::string(name),
              "model": Json::string(first_model),
            }),
          )
          changed = true
        } else {
          fixed.push(candidate)
        }
      }
      rewritten[alias_name] = Json::array(fixed)
    }
    if changed {
      llm["models"] = Json::object(rewritten)
    }
  }
  let merged = root_map(root)
  merged["llm"] = Json::object(llm)
  let candidate = Json::object(merged)
  // 校验：网关解析器说不行就不落盘
  let validated = @llm-gateway.parse_gateway_config(candidate) catch {
    _ =>
      return ConfigErr(
        "配置校验失败：请检查 base_url / key_ref / models",
      )
  }
  let _ = validated
  @llm-gateway.validate_references(validated) catch {
    _ => return ConfigErr("配置引用校验失败")
  }
  @config.save_yaml_file(config_path(data_dir), candidate) catch {
    _ => return ConfigErr("写入 config.yml 失败")
  }
  ConfigOk(Json::array(next))
}

///|
fn root_map(root : Json) -> Map[String, Json] {
  match root {
    Object(map) => map
    _ => Map([])
  }
}

///|
/// 删除一个上游；把它从所有模型别名的候选中也摘掉。
pub async fn delete_provider(data_dir : String, name : String) -> ConfigResult {
  let root = load_root(data_dir)
  let map = root_map(root)
  let llm = match map.get("llm") {
    Some(Object(inner)) => inner
    _ => return ConfigErr("配置里没有 llm 段")
  }
  let existing = match llm.get("providers") {
    Some(Array(list)) => list
    _ => []
  }
  let next : Array[Json] = []
  let mut removed = false
  let mut removed_ref = ""
  for item in existing {
    let item_name = match item {
      Object(fields) => text_of(fields, "name")
      _ => ""
    }
    if item_name == name {
      removed = true
      removed_ref = match item {
        Object(fields) => text_of(fields, "key_ref")
        _ => ""
      }
    } else {
      next.push(item)
    }
  }
  if !removed {
    return ConfigErr("没有这个上游：" + name)
  }
  llm["providers"] = Json::array(next)
  // 别名候选里引用被删上游的条目一并摘掉；摘空的别名整个删除，
  // 否则网关启动时 validate_references 会因悬空引用拒绝整份配置。
  let models_map = match llm.get("models") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  let pruned : Map[String, Json] = Map([])
  for alias_name, value in models_map {
    let candidates = match value {
      Array(items) => items
      _ => []
    }
    let kept : Array[Json] = []
    for candidate in candidates {
      let provider_name = match candidate {
        Object(fields) => text_of(fields, "provider")
        _ => ""
      }
      if provider_name != name {
        kept.push(candidate)
      }
    }
    if kept.length() > 0 {
      pruned[alias_name] = Json::array(kept)
    }
  }
  llm["models"] = Json::object(pruned)
  map["llm"] = Json::object(llm)
  let candidate = Json::object(map)
  let checked = @llm-gateway.parse_gateway_config(candidate) catch {
    _ => return ConfigErr("删除后配置不合法")
  }
  let _ = checked
  @config.save_yaml_file(config_path(data_dir), candidate) catch {
    _ => return ConfigErr("写入 config.yml 失败")
  }
  // 配置落盘成功后才删 vault 里的 key，避免配置没删成先把密钥弄丢。
  if removed_ref != "" {
    delete_api_key(data_dir, removed_ref) catch {
      _ => ()
    }
  }
  ConfigOk(Json::array(next))
}

///|
/// 模型别名列表（只读展示）。
pub async fn list_aliases(data_dir : String) -> Json {
  let root = load_root(data_dir)
  let map = root_map(root)
  let llm = match map.get("llm") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  let models = match llm.get("models") {
    Some(Object(inner)) => Json::object(inner)
    _ => Json::object(Map([]))
  }
  models
}

///|
/// 列出发行目录里已安装的插件包（磁盘视角）。
///
/// 为什么扫盘而不是查 `plugins` 表：V1 现在装插件的方式是
/// `yanzhi install` 往 `<data-dir>/plugins/<id>/` 写 `manifest.json`，
/// 没有走 plugin-system 的注册流程；表里是空的，扫盘才是"真实装了什么"。
pub async fn list_installed_plugins(data_dir : String) -> Array[Json] {
  let plugins_dir = data_dir + "/plugins"
  let out : Array[Json] = []
  let entries = @fs.readdir(plugins_dir) catch { _ => [] }
  for entry in entries {
    let manifest = plugins_dir + "/" + entry + "/manifest.json"
    let exists = @fs.exists(manifest) catch { _ => false }
    if !exists {
      continue
    }
    let raw = @fs.read_file(manifest) catch { _ => continue }
    let text = raw.text() catch { _ => "" }
    let parsed = @json.parse(text) catch { _ => Json::null() }
    let fields = match parsed {
      Object(inner) => inner
      _ => Map([])
    }
    let enabled = match fields.get("enabled") {
      Some(True) => true
      Some(False) => false
      _ => false
    }
    let has_bin = @fs.exists(plugins_dir + "/" + entry + "/bin") catch {
      _ => false
    }
    let config_schema = match fields.get("configSchema") {
      Some(value) => value.stringify()
      None => "{}"
    }
    let config = match fields.get("config") {
      Some(value) => value
      None => Json::object(Map([]))
    }
    out.push(
      Json::object({
        "id": Json::string(entry),
        "package": Json::string(text_of(fields, "package")),
        "version": Json::string(text_of(fields, "version")),
        "enabled": Json::boolean(enabled),
        "status": Json::string("inactive"),
        "has_sidecar": Json::boolean(has_bin),
        "permissions": match fields.get("permissions") {
          Some(Array(items)) => Json::array(items)
          _ => Json::array([])
        },
        "capabilities": match fields.get("capabilities") {
          Some(Array(items)) => Json::array(items)
          _ => Json::array([])
        },
        "config_schema": Json::string(config_schema),
        "config": config,
        "path": Json::string(manifest),
      }),
    )
  }
  out
}

///|
/// 读最近一份日志文件的末尾若干行。
///
/// V1 的日志走 `foundation/log` 的文件 sink（`<data-dir>/logs/*.log`，JSON 行），
/// 没有 `logs` 表；控制台直接读文件，比给日志建表更接近真实现状。
pub async fn tail_logs(data_dir : String, limit : Int32) -> Array[Json] {
  let dir = data_dir + "/logs"
  let entries = @fs.readdir(dir) catch { _ => [] }
  let mut newest = ""
  let mut newest_time = -1.0
  for entry in entries {
    if !entry.has_suffix(".log") {
      continue
    }
    let path = dir + "/" + entry
    let mtime = @fs.mtime(path) catch { _ => continue }
    let (secs, _nanos) = mtime
    let value = secs.to_double()
    if value > newest_time {
      newest_time = value
      newest = path
    }
  }
  if newest == "" {
    return []
  }
  let raw = @fs.read_file(newest) catch { _ => return [] }
  let text = raw.text() catch { _ => return [] }
  let lines : Array[String] = []
  for line in text.split("\n") {
    lines.push(line.to_owned())
  }
  let start = if lines.length() > limit { lines.length() - limit } else { 0 }
  let out : Array[Json] = []
  for i = start; i < lines.length(); i = i + 1 {
    let line = lines[i]
    if line.trim() == "" {
      continue
    }
    let parsed = @json.parse(line) catch { _ => Json::string(line) }
    out.push(parsed)
  }
  out
}

///|
/// 往控制台日志文件追加一行 JSON。
///
/// 为什么自己写文件而不是走 foundation/log 的 FileSink：
/// 这里只需要「把用户可见的操作留痕」，日志页读的就是同一批文件；
/// 不引入全局 logger 也避免控制台和 core 抢同一个 sink。
pub async fn append_log(
  data_dir : String,
  level : String,
  module_name : String,
  message : String,
) -> Unit {
  let dir = data_dir + "/logs"
  let _ = @fs.mkdir(dir, recursive=true, allow_exist=true) catch { _ => () }
  let day = @env.now() / 86400000UL
  let path = dir + "/console." + day.to_string() + ".log"
  let line = Json::object({
      "level": Json::string(level),
      "module": Json::string(module_name),
      "message": Json::string(message),
      "at": Json::number(@env.now().to_double()),
    })
  let _ = @fs.write_file(
    path,
    @utf8.encode(line.stringify() + "\n"),
    append=true,
    create_mode=@fs.CreateMode::OpenOrCreate,
    permission=384,
  ) catch {
    _ => ()
  }
  // 实时日志流：SSE `/api/events/logs` 订阅的就是这条事件。
  ignore(sse_hub_for(data_dir).publish("logs", "log", line))
}

///|
/// 把研志官方五组插件登记成插件清单（plugins/<id>/manifest.json）。
///
/// yanzhi install 只写人格文件与 world.yml，不会登记插件；
/// 控制台的「能力」页扫的就是这些 manifest，所以初始化时补上，
/// 让用户装完包就能看到五个插件（sidecar 二进制仍待构建）。
pub async fn install_official_plugins(data_dir : String) -> Int32 {
  let ids = ["world", "companion", "group", "media", "preset"]
  let mut count = 0
  for id in ids {
    let dir = data_dir + "/plugins/" + id
    let _ = @fs.mkdir(dir, recursive=true, allow_exist=true) catch { _ => () }
    let marker = dir + "/manifest.json"
    let content = Json::object({
      "id": Json::string(id),
      "package": Json::string("yanzhi"),
      "enabled": Json::boolean(true),
    }).stringify()
    let _ = @fs.write_file(
      marker,
      @utf8.encode(content),
      append=false,
      create_mode=@fs.CreateMode::OpenOrCreate,
      permission=384,
    ) catch {
      _ => ()
    }
    count = count + 1
  }
  count
}

///|
/// 发现上游模型：用表单里现填的 base_url + API Key（或已存的 key_ref）
/// 调上游 GET /models，返回模型 id 列表供前端勾选。
///
/// key 来源：优先用本次粘贴的 api_key；没填则按 key_ref 走 env/vault 解析。
/// 这样「先填 key 再点发现」和「已保存的上游重新发现」都能用。
pub async fn discover_models(
  data_dir : String,
  base_url : String,
  api_key : String,
  key_ref : String,
  protocol : String,
) -> ConfigResult {
  guard base_url != "" else { return ConfigErr("请先填 base_url") }
  let secret = if api_key != "" {
    api_key
  } else {
    lookup_api_key(data_dir, key_ref) catch {
      _ => ""
    }
  }
  let proto = if protocol == "" { "openai" } else { protocol }
  guard @llm-gateway.is_known_protocol(proto) else {
    return ConfigErr("未知协议：" + proto)
  }
  let models = @llm-gateway.list_models(base_url, secret, protocol=proto) catch {
    error =>
      return ConfigErr(
        "发现模型失败：" + @llm-gateway.LlmError::message(error),
      )
  }
  let items : Array[Json] = []
  for id in models {
    items.push(Json::string(id))
  }
  ConfigOk(Json::array(items))
}

///|
/// 供对话页模型选择器用：把所有上游的模型拍平成选项。
///
/// 每项 `{provider, model, label}`；`label` 形如 `provider · model`。
pub async fn list_model_options(data_dir : String) -> Array[Json] {
  let out : Array[Json] = []
  for view in list_providers(data_dir) {
    for model in view.models {
      out.push(
        Json::object({
          "provider": Json::string(view.name),
          "model": Json::string(model),
          "label": Json::string(view.name + " · " + model),
          "protocol": Json::string(view.protocol),
        }),
      )
    }
  }
  out
}
