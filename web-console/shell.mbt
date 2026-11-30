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
/// 页面外壳 HTML（内嵌 CSS、无外链；脚本走 `/app.js`）。
pub fn render_shell() -> String {
  let builder = StringBuilder()
  builder.write_string(
    "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
    "<title>研心控制台</title>" +
    "<style>" +
    ":root{--bg:#121212;--panel:#1c1c1c;--text:#e8e4da;--muted:#8a8578;--gold:#c9a86a}" +
    "body{margin:0;background:var(--bg);color:var(--text);font-family:system-ui,sans-serif}" +
    ".shell{display:flex;min-height:100vh}" +
    ".sidebar{width:220px;background:var(--panel);padding:16px;border-right:1px solid #2a2a2a}" +
    ".brand{font-size:18px;color:var(--gold);margin-bottom:20px}" +
    ".group-title{font-size:12px;color:var(--muted);margin:16px 0 8px;letter-spacing:.1em}" +
    ".nav{list-style:none;margin:0;padding:0}" +
    ".nav li{padding:8px 12px;border-radius:999px;cursor:pointer;margin-bottom:4px}" +
    ".nav li:hover{background:#262626}" +
    ".main{flex:1;padding:24px}" +
    "</style></head><body><div class=\"shell\">" +
    "<aside class=\"sidebar\"><div class=\"brand\">研心</div>" +
    "<div class=\"group-title\">工作台</div>" +
    nav_html(workbench_nav()) +
    "<div class=\"group-title\">配置模式</div>" +
    nav_html(config_nav()) +
    "</aside><main class=\"main\" id=\"content\">选择左侧入口</main>" +
    "</div><script src=\"/app.js\"></script></body></html>",
  )
  builder.to_string()
}
