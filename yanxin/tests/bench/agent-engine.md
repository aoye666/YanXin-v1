# agent-engine 性能基线

> 采集时间：2026-11-27
> 环境：MoonBit native（debug 构建）、Linux x86_64、容器沙箱

## 上下文组装

`assemble` 是纯函数（无 IO），基准用例见 `agent-engine/bench_test.mbt`。

| 指标 | 值 | 说明 |
| --- | --- | --- |
| 1000 条历史组装 | < 100ms（断言上界） | 个人服务单会话历史很少超过 1000 条 |
| 复杂度 | O(n) | 从最新往回填，不重复遍历 |

## 会话写入

`Session::append` 每次一个事务（`SELECT MAX(seq)` + `INSERT` + `UPDATE sessions`）。
`messages(session_id, seq)` 上有唯一索引，冲突会回滚重试。

## 稳定性

连续运行 `moon test agent-engine` 10 次，全部 26 passed / 0 failed（2026-11-27 实测）。

## 复现

```bash
cd yanxin
export PATH="$HOME/.moon/bin:$PATH"
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"
moon test agent-engine
```
