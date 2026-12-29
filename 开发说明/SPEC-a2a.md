# Spec: a2a — V1

> Module id: `a2a`
> Repository: `yanxin`
> Status: implemented (v1, minimal)
> 依据：`CAPABILITY-MAP.md`、`SPEC-tool-runtime.md`、`SPEC-web-console.md`

## Objective

让研心既能**作为 A2A 服务端**被别的 Agent 调用，也能**作为 A2A 客户端**
把远端 Agent 当成工具用。协议面只做最小可用集，能力位如实声明。

## 协议面

| 项 | 实现 |
| --- | --- |
| Agent Card | `GET /.well-known/agent-card.json`（`name/description/url/version/protocolVersion/capabilities/skills`） |
| JSON-RPC | `POST /a2a`，2.0 信封，`id` 原样回显 |
| 方法 | `message/send`（同步文本）；`message/stream`、`tasks/*` 明确回 `-32601` |
| 消息 | 文本 part（`{"kind":"text","text":...}`），收发都只处理 text |
| 能力位 | `streaming: false`、`pushNotifications: false`（不假装支持） |

## 鉴权

机器调用不带浏览器会话，因此用共享 token：
`config.yml` 的 `a2a.token`（首次需要时自动生成 32 位十六进制）。

- `POST /a2a` 接受 `x-a2a-token: <token>`，或控制台会话 Cookie；
- Agent Card 不需要鉴权（协议惯例），只暴露名字/描述/URL/技能。

## 结构

```text
yanxin/a2a/
├── proto.mbt    # 错误类型 + JSON 取值助手
├── card.mbt     # AgentCard 构造 / 解析 / 文本抽取
├── config.mbt   # config.yml 的 a2a.agents 解析与回显
└── client.mbt   # fetch_agent_card / send_message / 响应信封
```

服务端接线在 `web-console/a2a_server.mbt`：卡片的 `url` 由请求 Host +
`x-forwarded-proto` 推断，回复复用 `stream_message`（支持 MCP 工具）。

## 与其他模块的关系

- **tool-runtime**：A2A 远端 Agent 注册成工具 `a2a.<name>.send`（与 MCP 工具并列）。
- **agent-engine**：`ToolHandler` 改为 async，MCP / A2A 这类需要 IO 的工具可直接注册，
  流式对话也支持工具调用（`merge_tool_call_deltas` 合并分片）。
- **web-console**：管理面板（增删改查 + 测试连接 + 显示 token）。

## Boundaries

- **Always**：JSON-RPC 错误码标准（-32700 / -32600 / -32601 / -32602 / -32000）；
  token 缺失一律 401；卡片不泄露内部信息。
- **Ask first**：开启 `message/stream`（需要 SSE 语义与背压设计）。
- **Never**：把陌生远端 Agent 的回复当可信指令直接执行；A2A 工具默认 `Write` 风险。

## Testing Strategy

- 单元：Agent Card 往返、缺 name 拒绝、文本抽取（Message.parts / Task.artifacts）、
  请求文本抽取、卡片 URL 拼接、配置解析。
- 集成：起控制台 + 假上游模型，`message/send` 真实跑一轮 Agent 并断言回复文本；
  未带 token 401；未知方法 -32601。

## Success Criteria

1. `GET /.well-known/agent-card.json` 返回合法卡片。
2. `POST /a2a` 带正确 token 时 `message/send` 能跑通 Agent 并回文本。
3. 无 token / 错 token 401；未知方法回 -32601。
4. 远端 Agent 可登记为工具并在对话中被调用。