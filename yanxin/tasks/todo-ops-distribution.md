# Task List: ops-distribution — V1

> Plan: `tasks/plan-ops-distribution.md` · Spec: `../../../开发说明/SPEC-ops-distribution.md`

## Phase 1: CLI 补全

- [x] Task 01: `yanxin version` / `--json`
- [x] Task 02: `yanxin console`
- [x] Task 03: `yanxin migrate --from --to --dry-run`
- [x] Task 04: `yanxin doctor` 增强（db_writable / console_port）

## Phase 2: 安装器与 systemd

- [x] Task 05: `install.sh`（含 --dry-run）
- [x] Task 06: `uninstall.sh`
- [x] Task 07: `upgrade.sh`
- [x] Task 08: `systemd/yanxin.service`

## Phase 3: Docker

- [x] Task 09: 多阶段 Dockerfile（运行阶段 + 预编译二进制）
- [x] Task 10: docker-compose.yml + entrypoint

## Phase 4: 构建、CI 与验收

- [x] Task 11: `build-release.sh` + SHA256SUMS
- [x] Task 12: `verify-release.sh` / `smoke.sh`
- [x] Task 13: CI workflow
- [x] Task 14: 文档 / 交接 / 不 flake
