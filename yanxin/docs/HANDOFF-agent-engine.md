# agent-engine 模块交接（V1）

> spec：`../../../开发说明/SPEC-agent-engine.md` · 计划：`tasks/plan-agent-engine.md` · 账本：`tasks/todo-agent-engine.md`
> 最后更新：2026-11-27

## 结论

`agent-engine` 的 15 个任务全部完成（Phase 1–4）。全仓 86 个测试通过，
`moon check` 0 errors、`moon fmt --check` 干净。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 六张表迁移 + 幂等 | `agent_engine_test.mbt`「迁移」「迁移幂等」 |
| 消息往返序列化 | `agent_engine_test.mbt`「消息往返序列化无损」 |
| 会话 `seq` 单调 + 重开恢复 | `agent_engine_test.mbt`「会话：open 幂等」「重开数据库后 seq 继续单调」 |
| Agent 人格目录与读写 | `agent_engine_test.mbt`「Agent：创建人格目录与三件套」 |
| 四模式权限/记忆差异 | `agent_engine_test.mbt`「模式：四内置模板」 |
| 上下文组装（空/满/超预算） | `agent_engine_test.mbt`「上下文组装」×2 |
| 工具结果截断 | `agent_engine_test.mbt`「工具结果截断」×2 |
| 压缩记录/列出/回滚 | `agent_engine_test.mbt`「压缩：记录 → 列出 → 回滚」 |
| 任务状态机全转移 | `agent_engine_test.mbt`「任务状态机」「任务：创建 → 转移 → 运行记录」 |
| 审批门四模式 | `agent_engine_test.mbt`「审批门」×3 + 「命令解析」 |
| 工具调用解析 | `agent_engine_test.mbt`「工具调用解析」 |
| **Agent 循环真实 HTTP 往返** | `agent_engine_test.mbt`「Agent 循环：假上游下跑通一次对话」 |
| **流式分片回调 + 聚合落库** | `agent_engine_test.mbt`「流式运行：分片回调 + 聚合落库」 |
| SQL 注入防护 | `security_test.mbt`「Agent 名称含单引号不破坏 SQL」 |
| 超长消息 | `security_test.mbt`「超长消息内容可落库」 |
| 不 flake | 连续运行 `moon test agent-engine` 10 次全绿（见 `tests/bench/agent-engine.md`） |

## 已知偏差

1. **流式不支持工具调用**：`run_stream` 只在无工具调用时可用；上游返回 `tool_calls` 只计数不执行。
   原因：多轮工具往返在流式语义下没有清晰契约。后续若要支持，需引入「工具执行中」的流式事件。
2. **压缩不自动重写会话**：`Compression::record` 只落记录；摘要写回由调用方负责。
3. **token 估算近似**：`estimate_tokens` 按字符数近似，未接真实 usage 校正。
4. **`task_runs` 不含产物**：产物由 `tool-runtime` 的工作区约定承载。
5. **没有「工具执行超时」**：工具处理器是同步函数，长任务需要在 `tool-runtime` 层做超时。

## 下一模块入口

`memory`：需要
- `agent-engine` 的会话/消息表作为记忆的**来源**（哪些消息值得记忆）；
- `Compression` 的区间语义（`from_seq` / `to_seq`）；
- 记忆注入走 `ContextInput.memory`（已预留）。

`plugin-system`：需要
- 审批门的 `Risk` 与 `Decision` 作为插件工具权限的判定面；
- `RegisteredTool` 作为插件工具注册的中间表示。
