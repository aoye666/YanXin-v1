///|
/// 控制台页面资源（与 `preset/console_pages/` 下的静态文件一一对应）。
///
/// MoonBit 可执行文件不自带资源目录，安装器把这份内容写到
/// `<data_dir>/plugins/yanzhi.preset/console_pages/`；世界页同时写一份到
/// `<data_dir>/plugins/yanzhi.world/ui/`，供控制台 iframe 宿主按路径加载。
/// 页面脚本全部外链（`<script src="./…">`），契合 web-console 的 CSP `script-src 'self'`。
fn lines(rows : Array[String]) -> String {
  rows.join("\n") + "\n"
}

///|
/// 全部控制台页面文件（文件名 + 内容）。
pub fn console_pages() -> Array[(String, String)] {
  [
    ("index.html", index_html()),
    ("index.js", index_js()),
    ("world.html", world_html()),
    ("world.js", world_js()),
    ("console.css", console_css()),
  ]
}

///|
/// 页面描述（manifest 的 `consolePages`，供控制台二级菜单与 iframe 宿主使用）。
///
/// - `type=iframe` 表示复杂页面走 iframe + postMessage（Q100 双轨）；
/// - `path` 是相对插件安装目录的路径。
pub fn console_pages_manifest() -> Array[Json] {
  [
    Json::object({
      "id": Json::string("yanzhi.preset.overview"),
      "title": Json::string("研志预设"),
      "type": Json::string("iframe"),
      "path": Json::string("console_pages/index.html"),
      "postMessage": Json::boolean(true),
      "plugin": Json::string("yanzhi.preset"),
    }),
    Json::object({
      "id": Json::string("yanzhi.world.page"),
      "title": Json::string("世界"),
      "type": Json::string("iframe"),
      "path": Json::string("ui/world.html"),
      "postMessage": Json::boolean(true),
      "plugin": Json::string("yanzhi.world"),
    }),
  ]
}

///|
/// 世界页 iframe 的描述（和 `world` 插件 manifest 的 `consolePages` 同源）。
pub fn world_page_descriptor() -> Json {
  Json::object({
    "id": Json::string("yanzhi.world.page"),
    "title": Json::string("世界"),
    "type": Json::string("iframe"),
    "path": Json::string("ui/world.html"),
    "postMessage": Json::boolean(true),
    "plugin": Json::string("yanzhi.world"),
    "mode": Json::string("readonly-with-actions"),
  })
}

///|
fn index_html() -> String {
  lines([
    #|<!doctype html>,
    #|<html lang="zh-CN">,
    #|<head>,
    #|  <meta charset="utf-8">,
    #|  <meta name="viewport" content="width=device-width, initial-scale=1">,
    #|  <title>研志 · 预设总览</title>,
    #|  <link rel="stylesheet" href="./console.css">,
    #|</head>,
    #|<body data-plugin="yanzhi.preset" data-page="index">,
    #|  <h1>研志预设</h1>,
    #|  <p class="hint">四模式 + 五组官方插件 + 默认世界模板 + 渠道适配器 + 控制台页面。</p>,
    #|  <section id="modes"></section>,
    #|  <section id="plugins"></section>,
    #|  <section id="channels"></section>,
    #|  <p><a href="./world.html">打开世界页（iframe）</a></p>,
    #|  <script src="./index.js"></script>,
    #|</body>,
    #|</html>,
  ])
}

///|
fn index_js() -> String {
  lines([
    #|(function () {,
    #|  "use strict";,
    #|  function renderList(id, items) {,
    #|    var host = document.getElementById(id);,
    #|    if (!host || !Array.isArray(items)) return;,
    #|    host.textContent = "";,
    #|    items.forEach(function (item) {,
    #|      var li = document.createElement("li");,
    #|      li.textContent = typeof item === "string" ? item : (item.id || item.title || "");,
    #|      host.appendChild(li);,
    #|    });,
    #|  },
    #|  window.addEventListener("message", function (event) {,
    #|    var msg = event.data;,
    #|    if (!msg || typeof msg !== "object") return;,
    #|    if (msg.type === "yanzhi:preset.data" && msg.payload) {,
    #|      renderList("modes", msg.payload.modes);,
    #|      renderList("plugins", msg.payload.plugins);,
    #|      renderList("channels", msg.payload.channels);,
    #|    },
    #|  });,
    #|  if (window.parent && window.parent !== window) {,
    #|    window.parent.postMessage({ type: "yanzhi:preset.ready", page: "index" }, "*");,
    #|  },
    #|})();,
  ])
}

///|
fn world_html() -> String {
  lines([
    #|<!doctype html>,
    #|<html lang="zh-CN">,
    #|<head>,
    #|  <meta charset="utf-8">,
    #|  <meta name="viewport" content="width=device-width, initial-scale=1">,
    #|  <title>研志 · 世界页</title>,
    #|  <link rel="stylesheet" href="./console.css">,
    #|</head>,
    #|<body data-plugin="yanzhi.world" data-page="world">,
    #|  <h1>世界</h1>,
    #|  <p class="hint">只读展示地点、实体与最近事件；简单操作通过 postMessage 交核心治理。</p>,
    #|  <p id="tick"></p>,
    #|  <section id="places"></section>,
    #|  <section id="entities"></section>,
    #|  <section id="events"></section>,
    #|  <form id="action-form">,
    #|    <input id="action-input" type="text" placeholder="提交一个行动">,
    #|    <button type="submit">行动</button>,
    #|  </form>,
    #|  <form id="say-form">,
    #|    <input id="say-input" type="text" placeholder="在世界里发言">,
    #|    <button type="submit">发言</button>,
    #|  </form>,
    #|  <script src="./world.js"></script>,
    #|</body>,
    #|</html>,
  ])
}

///|
fn world_js() -> String {
  lines([
    #|(function () {,
    #|  "use strict";,
    #|  function send(msg) {,
    #|    if (window.parent && window.parent !== window) {,
    #|      window.parent.postMessage(msg, "*");,
    #|    },
    #|  },
    #|  function fill(id, items, field) {,
    #|    var host = document.getElementById(id);,
    #|    if (!host || !Array.isArray(items)) return;,
    #|    host.textContent = "";,
    #|    items.forEach(function (item) {,
    #|      var li = document.createElement("li");,
    #|      var text = field && item && item[field] ? item[field] : item;,
    #|      li.textContent = typeof text === "string" ? text : JSON.stringify(text);,
    #|      host.appendChild(li);,
    #|    });,
    #|  },
    #|  window.addEventListener("message", function (event) {
    #|    var msg = event.data;,
    #|    if (!msg || msg.type !== "yanzhi:world.data" || !msg.payload) return;,
    #|    var data = msg.payload;,
    #|    var tick = document.getElementById("tick");,
    #|    if (tick) tick.textContent = "tick: " + (data.tick || 0);,
    #|    fill("places", data.places, "name");,
    #|    fill("entities", data.entities, "name");,
    #|    fill("events", data.events, "content");,
    #|  });,
    #|  var actionForm = document.getElementById("action-form");,
    #|  if (actionForm) {,
    #|    actionForm.addEventListener("submit", function (event) {
    #|      event.preventDefault();,
    #|      var input = document.getElementById("action-input");,
    #|      var action = input && input.value.trim();,
    #|      if (action) send({ type: "yanzhi:world.action", action: action });,
    #|      if (input) input.value = "";,
    #|    });,
    #|  },
    #|  var sayForm = document.getElementById("say-form");,
    #|  if (sayForm) {,
    #|    sayForm.addEventListener("submit", function (event) {
    #|      event.preventDefault();,
    #|      var input = document.getElementById("say-input");,
    #|      var content = input && input.value.trim();,
    #|      if (content) send({ type: "yanzhi:world.say", content: content });,
    #|      if (input) input.value = "";,
    #|    });,
    #|  },
    #|  send({ type: "yanzhi:world.ready", page: "world" });,
    #|})();,
  ])
}

///|
fn console_css() -> String {
  lines([
    #|body { font-family: system-ui, sans-serif; margin: 1rem; color: #222; },
    #|h1 { font-size: 1.2rem; },
    #|.hint { color: #666; font-size: 0.9rem; },
    #|section { margin: 0.75rem 0; },
    #|ul { margin: 0.25rem 0; padding-left: 1.25rem; },
    #|form { display: flex; gap: 0.5rem; margin-top: 0.5rem; },
    #|input { flex: 1; padding: 0.35rem; },
  ])
}
