///|
/// 导航项。
pub struct NavItem {
  id : String
  title : String
  group : String
}

///|
pub fn NavItem::new(id : String, title : String, group : String) -> NavItem {
  { id, title, group, }
}

///|
/// 工作台 6 个一级入口。
pub fn workbench_nav() -> Array[NavItem] {
  [
    NavItem::new("dialogue", "对话", "工作台"),
    NavItem::new("tasks", "任务", "工作台"),
    NavItem::new("terminal", "终端", "工作台"),
    NavItem::new("files", "文件", "工作台"),
    NavItem::new("memory", "记忆", "工作台"),
    NavItem::new("scheduler", "定时", "工作台"),
  ]
}

///|
/// 配置模式 5 个一级分组。
pub fn config_nav() -> Array[NavItem] {
  [
    NavItem::new("overview", "总览", "配置模式"),
    NavItem::new("agents", "Agent 与人格", "配置模式"),
    NavItem::new("connection", "连接与模型", "配置模式"),
    NavItem::new("capability", "能力", "配置模式"),
    NavItem::new("system", "系统", "配置模式"),
  ]
}

///|
/// 导航页元数据（W8）：id / title / group / order。
/// 第三方页（插件页）按 group 注册，未声明分组时落「其他」不丢。
pub struct PageMeta {
  id : String
  title : String
  group : String
  order : Int32
}

///|
pub fn PageMeta::new(
  id : String,
  title : String,
  group : String,
  order~ : Int32 = 100,
) -> PageMeta {
  { id, title, group, order, }
}

///|
pub fn PageMeta::to_json(self : PageMeta) -> Json {
  Json::object({
    "id": Json::string(self.id),
    "title": Json::string(self.title),
    "group": Json::string(self.group),
    "order": Json::number(self.order.to_double()),
  })
}

///|
/// 未声明分组的第三方页兜底到「其他」。
pub fn PageMeta::from_json(value : Json) -> PageMeta {
  let id = setting_string(value, "id", "")
  let title = setting_string(value, "title", id)
  let group = setting_string(value, "group", "")
  let order = setting_int(value, "order", 100)
  PageMeta::new(id, title, if group == "" { "其他" } else { group }, order=order)
}

///|
pub fn builtin_pages() -> Array[PageMeta] {
  [
    PageMeta::new("dialogue", "对话", "工作台", order=10),
    PageMeta::new("tasks", "任务", "工作台", order=20),
    PageMeta::new("terminal", "终端", "工作台", order=30),
    PageMeta::new("files", "文件", "工作台", order=40),
    PageMeta::new("memory", "记忆", "工作台", order=50),
    PageMeta::new("scheduler", "定时", "工作台", order=60),
    PageMeta::new("overview", "总览", "配置模式", order=10),
    PageMeta::new("agents", "Agent 与人格", "配置模式", order=20),
    PageMeta::new("connection", "连接与模型", "配置模式", order=30),
    PageMeta::new("capability", "能力", "配置模式", order=40),
    PageMeta::new("plugin-pages", "插件页面", "配置模式", order=50),
    PageMeta::new("system", "系统", "配置模式", order=60),
  ]
}

///|
/// 合并内置页与第三方页：同 id 后者覆盖，未声明分组落「其他」。
pub fn merge_pages(
  builtin : Array[PageMeta],
  extra : Array[PageMeta],
) -> Array[PageMeta] {
  let merged : Array[PageMeta] = []
  for page in builtin {
    merged.push(page)
  }
  for page in extra {
    let normalized = if page.group == "" {
      PageMeta::new(page.id, page.title, "其他", order=page.order)
    } else {
      page
    }
    let mut replaced = false
    for i = 0; i < merged.length(); i = i + 1 {
      if merged[i].id == normalized.id {
        merged[i] = normalized
        replaced = true
        break
      }
    }
    if !replaced {
      merged.push(normalized)
    }
  }
  merged
}

///|
/// 按分组输出有序导航；「其他」兜底最后，组内按 order 升序。
pub fn group_pages(
  pages : Array[PageMeta],
) -> Array[(String, Array[PageMeta])] {
  let groups : Array[String] = []
  let buckets : Map[String, Array[PageMeta]] = Map([])
  for page in pages {
    let group = if page.group == "" { "其他" } else { page.group }
    match buckets.get(group) {
      Some(items) => items.push(page)
      None => {
        buckets[group] = [page]
        groups.push(group)
      }
    }
  }
  let rank = fn(name : String) -> Int32 {
    match name {
      "工作台" => 0
      "配置模式" => 1
      "其他" => 99
      _ => 50
    }
  }
  groups.sort_by(fn(a, b) {
    let ra = rank(a)
    let rb = rank(b)
    if ra != rb { ra - rb } else { a.compare(b) }
  })
  let out : Array[(String, Array[PageMeta])] = []
  for group in groups {
    let items = match buckets.get(group) {
      Some(value) => value
      None => []
    }
    items.sort_by(fn(a, b) {
      if a.order != b.order { a.order - b.order } else { a.id.compare(b.id) }
    })
    out.push((group, items))
  }
  out
}

///|
pub fn nav_html_from_pages(pages : Array[PageMeta]) -> String {
  let builder = StringBuilder()
  for (group, items) in group_pages(pages) {
    builder.write_string("<div class=\"group-title\">" + group + "</div>")
    builder.write_string("<ul class=\"nav\">")
    for item in items {
      builder.write_string(
        "<li data-page=\"" + item.id + "\">" + item.title + "</li>",
      )
    }
    builder.write_string("</ul>")
  }
  builder.to_string()
}

///|
pub fn nav_meta_json(pages : Array[PageMeta]) -> Json {
  let items : Array[Json] = []
  for page in pages {
    items.push(page.to_json())
  }
  Json::array(items)
}

///|
fn nav_html(items : Array[NavItem]) -> String {
  let builder = StringBuilder()
  builder.write_string("<ul class=\"nav\">")
  for item in items {
    builder.write_string(
      "<li data-page=\"" + item.id + "\">" + item.title + "</li>",
    )
  }
  builder.write_string("</ul>")
  builder.to_string()
}

///|
/// 共享样式（内嵌，无外链）。
fn base_style() -> String {
  ":root{--bg:#121212;--panel:#1c1c1c;--text:#e8e4da;--muted:#8a8578;--gold:#c9a86a}" +
  "*{box-sizing:border-box}" +
  "body{margin:0;background:var(--bg);color:var(--text);font-family:system-ui,-apple-system,sans-serif;font-size:14px}" +
  ".shell{display:flex;min-height:100vh}" +
  ".sidebar{width:220px;flex:0 0 220px;background:var(--panel);padding:16px;border-right:1px solid #2a2a2a}" +
  ".brand{font-size:18px;color:var(--gold);margin-bottom:20px;letter-spacing:.08em}" +
  ".group-title{font-size:12px;color:var(--muted);margin:16px 0 8px;letter-spacing:.1em}" +
  ".nav{list-style:none;margin:0;padding:0}" +
  ".nav li{padding:8px 12px;border-radius:999px;cursor:pointer;margin-bottom:4px;transition:background .12s}" +
  ".nav li:hover{background:#262626}" +
  ".nav li.active{background:#2f2a20;color:var(--gold)}" +
  ".main{flex:1;padding:24px 32px;min-width:0}" +
  ".topbar{display:flex;justify-content:space-between;align-items:center;margin-bottom:20px}" +
  ".topbar h1{font-size:16px;font-weight:600;margin:0;color:var(--muted);letter-spacing:.06em}" +
  ".btn{background:#2a2a2a;color:var(--text);border:1px solid #3a3a3a;border-radius:8px;padding:6px 12px;cursor:pointer;font-size:13px}" +
  ".btn:hover{border-color:var(--gold);color:var(--gold)}" +
  ".card{background:var(--panel);border:1px solid #2a2a2a;border-radius:12px;padding:18px;margin-bottom:16px;overflow-x:auto}" +
  ".grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:12px}" +
  ".stat .k{color:var(--muted);font-size:12px;margin-bottom:6px}" +
  ".stat .v{font-size:24px;color:var(--gold)}" +
  ".empty{color:var(--muted)}" +
  ".field{margin:10px 0}" +
  ".field label{display:block;font-size:12px;color:var(--muted);margin-bottom:5px}" +
  ".field input,.field textarea,.field select{width:100%;background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:8px 10px;font-size:13px}" +
  ".field input:focus,.field textarea:focus,.field select:focus{outline:none;border-color:var(--gold)}" +
  ".field label.row{display:flex;gap:6px;align-items:center;margin:3px 0;font-size:13px;color:var(--text)}" +
  ".field label.row input{width:auto}" +
  "#agent-sel,#persona-file,#persona-content,#agent-rename{background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:8px 10px;font-size:13px}" +
  "#persona-content{width:100%;font-family:ui-monospace,monospace;resize:vertical}" +
  "#agent-sel:focus,#persona-file:focus,#persona-content:focus,#agent-rename:focus{outline:none;border-color:var(--gold)}" +
  ".chat-card{display:flex;flex-direction:column}" +
  "#chat-agent,#chat-peer{background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:8px 10px;font-size:13px}" +
  ".chat-log{display:flex;flex-direction:column;gap:10px;max-height:52vh;overflow-y:auto;padding:6px 2px;margin:12px 0}" +
  ".msg{max-width:85%;padding:10px 12px;border-radius:12px;white-space:pre-wrap;word-break:break-word;font-size:14px;line-height:1.5}" +
  ".msg.user{align-self:flex-end;background:var(--gold);color:#1a1408}" +
  ".msg.bot{align-self:flex-start;background:#242424;border:1px solid #2e2e2e}" +
  ".msg .answer{white-space:pre-wrap;word-break:break-word}" +
  ".think{margin-bottom:8px}" +
  ".think summary{cursor:pointer;color:var(--muted);font-size:13px;list-style:none;display:flex;align-items:center;gap:6px}" +
  ".think summary::-webkit-details-marker{display:none}" +
  ".think summary::after{content:'▾';font-size:11px}" +
  ".think[open] summary::after{content:'▴'}" +
  ".think-body{border-left:2px solid #3a3a3a;padding-left:10px;margin:8px 0;color:var(--muted);font-size:13px;white-space:pre-wrap;word-break:break-word}" +
  ".chat-composer{display:flex;gap:8px;align-items:flex-end}" +
  ".chat-composer textarea{flex:1;background:#141414;border:1px solid #333;border-radius:10px;color:var(--text);padding:10px;font-size:14px;resize:vertical}" +
  ".fm-path{color:var(--muted);font-size:12px;margin-right:auto}" +
  ".fm-list{margin:12px 0;display:flex;flex-direction:column;gap:2px}" +
  ".fm-row{display:flex;gap:8px;align-items:center;padding:8px 10px;border-radius:8px;cursor:pointer}" +
  ".fm-row:hover{background:#262626}" +
  ".fm-icon{color:var(--muted);font-size:11px;border:1px solid #333;border-radius:4px;padding:1px 5px;flex:0 0 auto}" +
  ".fm-name{word-break:break-all}" +
  ".fm-title{color:var(--muted);font-size:12px;margin:8px 0}" +
  ".fm-editor textarea{width:100%;background:#141414;border:1px solid #333;border-radius:10px;color:var(--text);padding:10px;font-family:ui-monospace,monospace;font-size:13px;resize:vertical}" +
  ".cap-list{margin:10px 0;display:flex;flex-direction:column;gap:4px}" +
  ".cap-row{display:flex;gap:8px;align-items:center;padding:7px 9px;border-radius:8px;background:#181818}" +
  ".cap-name{color:var(--gold);min-width:90px}" +
  ".cap-row .mono{color:var(--muted);flex:1;word-break:break-all;font-size:12px}" +
  ".cap-form{margin-top:10px;border-top:1px solid #2a2a2a;padding-top:10px}" +
  ".cap-form .field{margin:8px 0}" +
  ".cap-form input,.cap-form select,.cap-form textarea{width:100%;background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:7px 9px;font-size:13px}" +
  ".cap-token{color:var(--muted);font-size:12px;word-break:break-all}" +
  ".prov-editor{border-top:1px solid #2a2a2a;margin-top:12px;padding-top:12px}" +
  ".prov-row{flex-wrap:wrap;gap:6px}" +
  ".prov-row .cap-name{flex:0 0 auto;min-width:auto}" +
  ".prov-meta{flex:1 1 100% !important;order:2;white-space:normal;line-height:1.5}" +
  ".prov-row button{order:3;flex:0 0 auto}" +
  ".prov-title{color:var(--gold);font-size:13px;margin-bottom:8px}" +
  ".prov-editor .field{margin:8px 0}" +
  ".prov-editor input,.prov-editor select{width:100%;background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:7px 9px;font-size:13px}" +
  ".model-row{display:flex;gap:6px;align-items:center;margin:6px 0}" +
  ".model-row input{flex:1;background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:7px 9px;font-size:13px}" +
  ".toolhint{color:var(--gold);font-size:12px;margin:4px 0}" +
  ".chk{display:inline-flex;align-items:center;gap:6px;font-size:12px;color:var(--muted);cursor:pointer;white-space:nowrap}" +
  ".chk input{accent-color:var(--gold);margin:0}" +
  ".row{display:flex;gap:8px;align-items:center;flex-wrap:wrap}" +
  ".primary{background:var(--gold);color:#1a1408;border-color:var(--gold);font-weight:600}" +
  ".card h3{font-size:13px;color:var(--muted);margin:0 0 10px;font-weight:500}" +
  ".err{color:#e08b8b}" +
  ".login-wrap{display:flex;min-height:100vh;align-items:center;justify-content:center}" +
  ".login{width:320px;background:var(--panel);border:1px solid #2a2a2a;border-radius:14px;padding:28px}" +
  ".login h1{font-size:20px;color:var(--gold);margin:0 0 6px}" +
  ".login p{color:var(--muted);font-size:13px;margin:0 0 20px}" +
  ".login label{display:block;font-size:12px;color:var(--muted);margin:12px 0 6px}" +
  ".login input{width:100%;background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:9px 11px;font-size:14px}" +
  ".login input:focus{outline:none;border-color:var(--gold)}" +
  ".login button{width:100%;margin-top:20px;background:var(--gold);color:#1a1408;border:none;border-radius:8px;padding:10px;font-size:14px;font-weight:600;cursor:pointer}" +
  ".login .msg{margin-top:12px;font-size:13px;min-height:18px}" +
  "table{width:100%;border-collapse:collapse;font-size:13px}" +
  "th,td{text-align:left;padding:8px 10px;border-bottom:1px solid #262626}" +
  "th{color:var(--muted);font-weight:500}" +
  ".mono{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px}" +
  ".cards{display:none}" +
  ".kv{margin:6px 0}" +
  ".kv .k{display:block;color:var(--muted);font-size:12px;margin-bottom:2px}" +
  ".kv .v{display:block;word-break:break-all;overflow-wrap:anywhere}" +
  ".nav-toggle{display:none}" +
  ".scrim{display:none}" +
  "@media (max-width:760px){body{overflow-x:hidden}.shell{flex-direction:column}.nav-toggle{display:inline-block}.sidebar{position:fixed;left:0;top:0;bottom:0;width:270px;flex:none;z-index:40;transform:translateX(-105%);transition:transform .25s ease;overflow-y:auto;border-right:1px solid #2a2a2a;border-bottom:none;padding:16px;box-shadow:0 0 24px rgba(0,0,0,.5)}.sidebar.open{transform:translateX(0)}.scrim{position:fixed;inset:0;background:rgba(0,0,0,.5);z-index:30}.scrim.on{display:block}.nav{display:block}.nav li{margin-bottom:4px}.main{padding:16px;min-width:0}.tbl{display:none}.cards{display:block}.row-card{margin-bottom:12px}.grid{grid-template-columns:repeat(auto-fill,minmax(140px,1fr))}.login{width:auto;margin:16px}}"
}

///|
/// 登录页 HTML。
pub fn render_login() -> String {
  render_login_with_nonce("")
}

///|
pub fn render_login_with_nonce(nonce : String) -> String {
  "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
  "<title>研心控制台 · 登录</title><style>" +
  base_style() +
  "</style></head><body><div class=\"login-wrap\"><form class=\"login\" id=\"login-form\">" +
  "<h1>研心</h1><p>本地控制台 · 请登录</p>" +
  "<label for=\"username\">用户名</label>" +
  "<input id=\"username\" name=\"username\" autocomplete=\"username\" value=\"admin\">" +
  "<label for=\"password\">密码</label>" +
  "<input id=\"password\" name=\"password\" type=\"password\" autocomplete=\"current-password\">" +
  "<button type=\"submit\">登录</button>" +
  "<div class=\"msg err\" id=\"login-msg\"></div>" +
  "</form></div><script nonce=\"" +
  nonce +
  "\" src=\"/app.js\"></script></body></html>"
}

///|
/// 页面外壳 HTML（内嵌 CSS、无外链；脚本走 `/app.js`，带 CSP nonce）。
///
/// `csrf` 是服务端派生的 CSRF token，写进 `<meta name="csrf-token">`：
/// session cookie 是 `HttpOnly`，JS 读不到，只能靠这个 meta 把值传过去。
///
/// `workspace` 是 Agent 的工作区路径，写进 `<meta name="agent-workspace">`，
/// 对话页据此提示"文件落在哪"，免得用户以为它没手。
pub fn render_shell(
  csrf~ : String = "",
  workspace~ : String = "",
  nonce~ : String = "",
  extra_pages~ : Array[PageMeta] = [],
) -> String {
  let pages = merge_pages(builtin_pages(), extra_pages)
  "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
  "<meta name=\"csrf-token\" content=\"" +
  csrf +
  "\">" +
  "<meta name=\"agent-workspace\" content=\"" +
  workspace +
  "\">" +
  "<meta name=\"nav-meta\" content=\"" +
  nav_meta_json(pages).stringify().replace_all(old="\"", new="&quot;") +
  "\">" +
  "<title>研心控制台</title><style>" +
  base_style() +
  "</style></head><body><div class=\"shell\">" +
  "<aside class=\"sidebar\"><div class=\"brand\">研心</div>" +
  nav_html_from_pages(pages) +
  "<div class=\"group-title\">会话</div>" +
  "<ul class=\"nav\"><li id=\"logout\">退出登录</li></ul>" +
  "</aside><main class=\"main\">" +
  "<div class=\"topbar\"><button class=\"btn nav-toggle\" id=\"nav-toggle\" aria-label=\"切换导航\">☰</button><h1 id=\"page-title\">总览</h1><button class=\"btn\" id=\"refresh\">刷新</button></div>" +
  "<div id=\"content\"><div class=\"empty\">选择左侧入口</div></div>" +
  "</main></div><div class=\"scrim\" id=\"scrim\"></div><script nonce=\"" +
  nonce +
  "\" src=\"/app.js\"></script></body></html>"
}

///|
/// 初始化向导页 HTML（6 步，无外链、无内联脚本）。
pub fn render_wizard(csrf~ : String = "", nonce~ : String = "") -> String {
  "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
  "<meta name=\"csrf-token\" content=\"" +
  csrf +
  "\">" +
  "<title>研心 · 初始化</title><style>" +
  base_style() +
  ".wizard{max-width:560px;margin:40px auto;padding:0 16px}" +
  ".steps{display:flex;gap:6px;margin-bottom:24px;flex-wrap:wrap}" +
  ".steps span{font-size:12px;color:var(--muted);padding:4px 10px;border-radius:999px;border:1px solid #2a2a2a}" +
  ".steps span.on{color:var(--gold);border-color:var(--gold)}" +
  ".steps span.done{color:#7fbf7f;border-color:#3a5a3a}" +
  ".field{margin:14px 0}" +
  ".field label{display:block;font-size:12px;color:var(--muted);margin-bottom:6px}" +
  ".field input,.field select{width:100%;background:#141414;border:1px solid #333;border-radius:8px;color:var(--text);padding:9px 11px;font-size:14px}" +
  ".field input:focus,.field select:focus{outline:none;border-color:var(--gold)}" +
  ".actions{display:flex;gap:10px;margin-top:22px}" +
  ".actions .btn{flex:1;padding:10px}" +
  ".actions .primary{background:var(--gold);color:#1a1408;border-color:var(--gold);font-weight:600}" +
  ".hint{color:var(--muted);font-size:12px;margin-top:10px;line-height:1.6}" +
  "</style></head><body><div class=\"wizard\">" +
  "<h1 style=\"font-size:20px;color:var(--gold);margin:0 0 6px\">初始化研心</h1>" +
  "<p class=\"hint\">完成这几步就能开始用。带「可跳过」的步骤可以直接下一步。</p>" +
  "<div class=\"steps\" id=\"steps\"></div>" +
  "<div class=\"card\" id=\"step-body\"><div class=\"empty\">加载中…</div></div>" +
  "<div class=\"actions\"><button class=\"btn\" id=\"prev\">上一步</button>" +
  "<button class=\"btn\" id=\"skip\">跳过</button>" +
  "<button class=\"btn primary\" id=\"next\">下一步</button></div>" +
  "<div class=\"hint err\" id=\"wizard-msg\"></div>" +
  "</div><script nonce=\"" +
  nonce +
  "\" src=\"/app.js\"></script></body></html>"
}
