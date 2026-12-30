#!/usr/bin/env python3
"""假插件 sidecar：按 SPEC-plugin-system.md 的 JSON-RPC 契约实现。

不依赖真实插件二进制，由集成测试复制到临时目录并配合 manifest.json 启动。
行为由 `plugin/init` 的 `config` 控制：

- crash_on_start: bool      —— 收到 plugin/start 时直接退出（崩溃恢复）
- crash_after_init: bool    —— 回完 plugin/init 后退出（崩溃恢复）
- crash_on_tool: bool       —— 收到 tool/call 名为 "crash" 时退出
- health_status: str        —— plugin/health 返回的 status（默认 healthy）
- init_delay_ms / health_delay_ms / tool_delay_ms: int —— 人为延迟
- event_log: str            —— 把每条 event/dispatch 追加为 JSON 行
- ready_marker: str         —— 启动完成后写入 "ready"（重载测试用）
- host_log: str             —— init 阶段先发一条 host/log 请求并等待回包
- host_log_reply: str       —— 把 host/log 的回包写到这里（诊断用）
- tools: list               —— 覆盖默认工具声明列表
"""

import json
import os
import socket
import sys
import time

PLUGIN_ID_BASE = 1_000_001
DEFAULT_TOOLS = [
    {"name": "echo", "description": "回显参数", "risk": "read", "parameters": '{"type":"object"}'},
    {"name": "ping", "description": "健康检查工具", "risk": "read", "parameters": "{}"},
    {"name": "crash", "description": "让插件退出", "risk": "dangerous", "parameters": "{}"},
]


def log_line(sock_file, payload):
    sock_file.write((json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))
    sock_file.flush()


def read_line(sock_file):
    raw = sock_file.readline()
    if not raw:
        return None
    text = raw.decode("utf-8", errors="replace").strip()
    return text if text else None


def send_host_request(sock_file, msg_id, method, params):
    log_line(sock_file, {
        "jsonrpc": "2.0",
        "id": msg_id,
        "method": method,
        "params": params,
    })
    while True:
        line = read_line(sock_file)
        if line is None:
            return None
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        if msg.get("id") != msg_id or "method" in msg:
            continue
        return msg


def append_json_line(path, obj):
    if not path:
        return
    with open(path, "a", encoding="utf-8") as f:
        f.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
        f.flush()


def write_text(path, text):
    if not path:
        return
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
        f.flush()


def sleep_ms(config, key):
    value = int(config.get(key, 0) or 0)
    if value > 0:
        time.sleep(value / 1000.0)


def main():
    sock_path = None
    args = sys.argv[1:]
    for i, arg in enumerate(args):
        if arg == "--ipc" and i + 1 < len(args):
            sock_path = args[i + 1]
    if not sock_path:
        sock_path = os.environ.get("YANXIN_FAKE_PLUGIN_SOCK", "")
    if not sock_path:
        sys.stderr.write("fake_plugin: missing --ipc <socket>\n")
        return 2

    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        if os.path.exists(sock_path):
            os.unlink(sock_path)
        server.bind(sock_path)
        server.listen(1)
    except OSError as e:
        sys.stderr.write("fake_plugin: bind failed: %s\n" % e)
        return 2

    try:
        conn, _ = server.accept()
    except OSError as e:
        sys.stderr.write("fake_plugin: accept failed: %s\n" % e)
        return 2

    config = {}
    tool_specs = DEFAULT_TOOLS
    host_id = PLUGIN_ID_BASE
    with conn.makefile("rwb", buffering=0) as stream:
        while True:
            line = read_line(stream)
            if line is None:
                break
            try:
                msg = json.loads(line)
            except ValueError:
                log_line(stream, {"jsonrpc": "2.0", "id": 0, "error": {"code": -32700, "message": "invalid json"}})
                continue
            if "method" not in msg:
                continue
            msg_id = msg.get("id", 0)
            method = msg["method"]
            params = msg.get("params") or {}

            if method == "plugin/init":
                sleep_ms(config, "init_delay_ms")
                config = params.get("config") or {}
                if isinstance(config, dict) and isinstance(config.get("tools"), list):
                    tool_specs = config["tools"]
                else:
                    tool_specs = DEFAULT_TOOLS
                host_message = config.get("host_log") if isinstance(config, dict) else None
                if host_message:
                    reply = send_host_request(stream, host_id, "host/log", {
                        "level": "info",
                        "message": host_message,
                    })
                    host_id += 1
                    append_json_line(config.get("host_log_reply"), reply or {"error": "no reply"})
                log_line(stream, {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {"ok": True, "tools": tool_specs},
                })
                if config.get("crash_after_init"):
                    return 3
                continue

            if method == "plugin/start":
                if config.get("crash_on_start"):
                    return 2
                write_text(config.get("ready_marker"), "ready")
                log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "result": {"ok": True}})
                continue

            if method == "plugin/stop":
                log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "result": {"ok": True}})
                break

            if method == "plugin/health":
                sleep_ms(config, "health_delay_ms")
                status = config.get("health_status", "healthy")
                log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "result": {"status": status}})
                continue

            if method == "tool/list":
                log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "result": {"tools": tool_specs}})
                continue

            if method == "tool/call":
                sleep_ms(config, "tool_delay_ms")
                name = params.get("name", "")
                arguments = params.get("arguments", {})
                if name == "crash" or (name == "echo" and config.get("crash_on_tool")):
                    return 4
                if name == "fail":
                    log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "error": {"code": -32000, "message": "tool failed"}})
                    continue
                result = {"ok": True, "tool": name, "arguments": arguments}
                log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "result": result})
                continue

            if method == "event/dispatch":
                append_json_line(config.get("event_log"), {
                    "event": params.get("event", ""),
                    "data": params.get("data"),
                })
                log_line(stream, {"jsonrpc": "2.0", "id": msg_id, "result": {"ok": True}})
                continue

            log_line(stream, {
                "jsonrpc": "2.0",
                "id": msg_id,
                "error": {"code": -32601, "message": "unknown method: %s" % method},
            })

    conn.close()
    server.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
