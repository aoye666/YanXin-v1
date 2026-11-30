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
  ".card{background:var(--panel);border:1px solid #2a2a2a;border-radius:12px;padding:18px;margin-bottom:16px}" +
  ".grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:12px}" +
  ".stat .k{color:var(--muted);font-size:12px;margin-bottom:6px}" +
  ".stat .v{font-size:24px;color:var(--gold)}" +
  ".empty{color:var(--muted)}" +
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
  "@media (max-width:760px){.shell{flex-direction:column}.sidebar{width:100%;flex:none;border-right:none;border-bottom:1px solid #2a2a2a;padding:12px 16px}.nav{display:flex;flex-wrap:wrap;gap:4px}.nav li{margin:0}.main{padding:16px}.grid{grid-template-columns:repeat(auto-fill,minmax(140px,1fr))}.login{width:auto;margin:16px}}"
}

///|
/// 登录页 HTML。
pub fn render_login() -> String {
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
  "</form></div><script src=\"/app.js\"></script></body></html>"
}

///|
/// 页面外壳 HTML（内嵌 CSS、无外链；脚本走 `/app.js`）。
pub fn render_shell() -> String {
  "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
  "<title>研心控制台</title><style>" +
  base_style() +
  "</style></head><body><div class=\"shell\">" +
  "<aside class=\"sidebar\"><div class=\"brand\">研心</div>" +
  "<div class=\"group-title\">工作台</div>" +
  nav_html(workbench_nav()) +
  "<div class=\"group-title\">配置模式</div>" +
  nav_html(config_nav()) +
  "<div class=\"group-title\">会话</div>" +
  "<ul class=\"nav\"><li id=\"logout\">退出登录</li></ul>" +
  "</aside><main class=\"main\">" +
  "<div class=\"topbar\"><h1 id=\"page-title\">总览</h1><button class=\"btn\" id=\"refresh\">刷新</button></div>" +
  "<div id=\"content\"><div class=\"empty\">选择左侧入口</div></div>" +
  "</main></div><script src=\"/app.js\"></script></body></html>"
}
