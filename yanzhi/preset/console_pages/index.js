(function () {
  "use strict";
  function renderList(id, items) {
    var host = document.getElementById(id);
    if (!host || !Array.isArray(items)) return;
    host.textContent = "";
    items.forEach(function (item) {
      var li = document.createElement("li");
      li.textContent = typeof item === "string" ? item : (item.id || item.title || "");
      host.appendChild(li);
    });
  }
  window.addEventListener("message", function (event) {
    var msg = event.data;
    if (!msg || typeof msg !== "object") return;
    if (msg.type === "yanzhi:preset.data" && msg.payload) {
      renderList("modes", msg.payload.modes);
      renderList("plugins", msg.payload.plugins);
      renderList("channels", msg.payload.channels);
    }
  });
  if (window.parent && window.parent !== window) {
    window.parent.postMessage({ type: "yanzhi:preset.ready", page: "index" }, "*");
  }
})();
