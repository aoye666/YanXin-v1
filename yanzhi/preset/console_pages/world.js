(function () {
  "use strict";
  function send(msg) {
    if (window.parent && window.parent !== window) {
      window.parent.postMessage(msg, "*");
    }
  }
  function fill(id, items, field) {
    var host = document.getElementById(id);
    if (!host || !Array.isArray(items)) return;
    host.textContent = "";
    items.forEach(function (item) {
      var li = document.createElement("li");
      var text = field && item && item[field] ? item[field] : item;
      li.textContent = typeof text === "string" ? text : JSON.stringify(text);
      host.appendChild(li);
    });
  }
  window.addEventListener("message", function (event) {
    var msg = event.data;
    if (!msg || msg.type !== "yanzhi:world.data" || !msg.payload) return;
    var data = msg.payload;
    var tick = document.getElementById("tick");
    if (tick) tick.textContent = "tick: " + (data.tick || 0);
    fill("places", data.places, "name");
    fill("entities", data.entities, "name");
    fill("events", data.events, "content");
  });
  var actionForm = document.getElementById("action-form");
  if (actionForm) {
    actionForm.addEventListener("submit", function (event) {
      event.preventDefault();
      var input = document.getElementById("action-input");
      var action = input && input.value.trim();
      if (action) send({ type: "yanzhi:world.action", action: action });
      if (input) input.value = "";
    });
  }
  var sayForm = document.getElementById("say-form");
  if (sayForm) {
    sayForm.addEventListener("submit", function (event) {
      event.preventDefault();
      var input = document.getElementById("say-input");
      var content = input && input.value.trim();
      if (content) send({ type: "yanzhi:world.say", content: content });
      if (input) input.value = "";
    });
  }
  send({ type: "yanzhi:world.ready", page: "world" });
})();
