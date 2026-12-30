///|
/// 插件页面宿主骨架（W7 / Q100）。
///
/// 插件在 manifest 的 `consolePages`（或 `pages`）里声明页面：
/// `[{"id":"world","title":"世界","path":"index.html","group":"世界","order":10}]`。
/// 宿主只提供 iframe 容器与 postMessage 通道（严格校验 origin + source），
/// 不实现具体插件页内容。

///|
fn single_segment_ok(value : String) -> Bool {
  if value == "" || value == "." || value == ".." || value.contains("/") ||
    value.contains("\\") || value.contains("..") {
    return false
  }
  for ch in value {
    let ok = (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') || ch == '_' || ch == '-' || ch == '.'
    guard ok else { return false }
  }
  true
}

///|
/// 扫描所有已安装插件的页面声明，未声明分组的落「其他」（W8 兜底）。
pub async fn plugin_page_descriptors(data_dir : String) -> Array[Json] {
  let root = data_dir + "/plugins"
  let plugins = @fs.readdir(root) catch { _ => return [] }
  let pages : Array[Json] = []
  for plugin_id in plugins {
    guard single_segment_ok(plugin_id) else { continue }
    let manifest_path = root + "/" + plugin_id + "/manifest.json"
    let raw = @fs.read_file(manifest_path) catch { _ => continue }
    let text = raw.text() catch { _ => continue }
    let parsed = @json.parse(text) catch { _ => continue }
    let declared = match parsed {
      Object(map) =>
        match map.get("consolePages") {
          Some(value) => value
          None =>
            match map.get("pages") {
              Some(value) => value
              None => Json::array([])
            }
        }
      _ => Json::array([])
    }
    match declared {
      Array(items) =>
        for item in items {
          let id = setting_string(item, "id", "")
          let title = setting_string(item, "title", id)
          let path = setting_string(item, "path", "index.html")
          guard single_segment_ok(id) && single_segment_ok(path) else { continue }
          let group = setting_string(item, "group", "")
          let order = setting_int(item, "order", 100)
          pages.push(
            Json::object({
              "plugin_id": Json::string(plugin_id),
              "id": Json::string(id),
              "title": Json::string(title),
              "path": Json::string(path),
              "url": Json::string("/plugin-pages/" + plugin_id + "/" + path),
              "group": Json::string(if group == "" { "其他" } else { group }),
              "order": Json::number(order.to_double()),
            }),
          )
        }
      _ => ()
    }
  }
  pages
}

///|
/// 无插件静态资源时的宿主骨架页：只做 postMessage 握手，不内联未授权脚本。
/// 页面本身由服务端带 CSP nonce 输出，脚本标签带 nonce。
pub fn plugin_page_host_html(
  plugin_id : String,
  nonce : String,
  csrf : String,
) -> String {
  let safe_id = plugin_id.replace_all(old="\"", new="")
  let safe_csrf = csrf.replace_all(old="\"", new="")
  "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
  "<meta name=\"csrf-token\" content=\"" + safe_csrf + "\">" +
  "<title>插件页面 · " +
  safe_id +
  "</title></head><body><div id=\"plugin-root\" class=\"card\">插件页面宿主：" +
  safe_id +
  "</div><script nonce=\"" +
  nonce +
  "\">" +
  "(function(){const id='" + safe_id + "';" +
  "const meta=document.querySelector('meta[name=\"csrf-token\"]');" +
  "const csrf=meta?meta.getAttribute('content'):'';" +
  "if(window.parent&&window.parent!==window){" +
  "window.parent.postMessage({type:'yanxin-plugin:ready',pluginId:id},location.origin);" +
  "}" +
  "window.addEventListener('message',function(ev){" +
  "if(ev.origin!==location.origin||!ev.data||ev.data.type!=='yanxin-plugin:context')return;" +
  "const root=document.getElementById('plugin-root');" +
  "if(root)root.textContent='已连接插件宿主：'+id+' · 插件 '+ev.data.pluginId;" +
  "});})();" +
  "</script></body></html>"
}

///|
/// 处理 `/plugin-pages/<plugin_id>/<file>`：
/// 有插件静态页就直接返回（带 iframe 例外安全头），否则返回宿主骨架页。
pub async fn serve_plugin_page(
  app : ConsoleApp,
  plugin_id : String,
  file : String,
  nonce : String,
  csrf : String,
) -> HttpResult {
  guard single_segment_ok(plugin_id) else {
    return HttpResult::new(404, json_error("not_found").stringify())
  }
  let page_file = if file == "" { "index.html" } else { file }
  guard single_segment_ok(page_file) else {
    return HttpResult::new(404, json_error("not_found").stringify())
  }
  let path = app.data_dir + "/plugins/" + plugin_id + "/console_pages/" + page_file
  let body = @fs.read_file(path) catch {
    _ => return HttpResult::new(
      200,
      plugin_page_host_html(plugin_id, nonce, csrf),
      content_type="text/html; charset=utf-8",
    )
  }
  let text = body.text() catch {
    _ => return HttpResult::new(
      200,
      plugin_page_host_html(plugin_id, nonce, csrf),
      content_type="text/html; charset=utf-8",
    )
  }
  HttpResult::new(200, text, content_type="text/html; charset=utf-8")
}
