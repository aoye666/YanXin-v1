# 交接文档：研心 / 研志 V1

> 交接时间：2026-11-30（最新）
> **新会话请先读完本文，再动手。**

---

## 0. 一句话现状

**仓库**：<https://cnb.cool/aoye666/yanxin-v1>（CNB **私有**，monorepo，`moon.work` 含 `yanxin` + `yanzhi`）
**12 个模块的 SPEC 全部走完**，可运行产物齐备：

| 仓库目录 | 模块 | 状态 |
| --- | --- | --- |
| `yanxin/` | foundation / agent-engine / memory / plugin-system / scheduler / tool-runtime / channel-gateway | ✅ 全部任务完成 |
| `yanxin/` | llm-gateway | ✅ 13/13（vault 接线 / provider.models 严格校验待补） |
| `yanxin/` | web-console | ✅ 认证 + 登录页 + 工作台 + SSE/WS + 对话发送；任务创建待补 |
| `yanxin/` | ops-distribution | ✅ CLI（version/console/migrate）+ 安装器 + systemd + Docker + 打包 + CI |
| `yanzhi/` | yanzhi-plugins（world / companion / group / media / preset） | ✅ 纯逻辑层（13 测试：5+3+3+1+1） |
| `yanzhi/` | yanzhi-agent | ✅ 包清单 + 组装 + boot.md + verify + `yanzhi` CLI（12 测试） |

- **测试**：`moon check` 0 errors；`moon test` **335 全绿**（2026-12-13，含四协议 / PTY / 人格 / 抽屉 / 流式 / 思维链 / 文件 / MCP / A2A / 上游编辑 / 新对话 / 模型选择测试）
- 发行包可构建，`ops-distribution/scripts/verify-release.sh` 通过
- Web 控制台 agent-browser 实测：登录 → 总览卡片 → 各页面渲染

## 0.1 剩余工作（按优先级）

| # | 工作 | 入口 | 备注 |
| --- | --- | --- | --- |
| 1 | **web-console 任务创建 / 取消** | `yanxin/web-console/api.mbt` | 对话已可发送（`/api/chat/send`）；任务只读 |
| 2 | **SSE 真实事件源** | `yanxin/web-console/sse.mbt` + `server.mbt` | 端点已通，事件源待接日志 / 任务轨迹 / 聊天 chunk |
| 3 | **yanzhi 插件打包为 sidecar** | `yanzhi/{world,companion,group,media,preset}/` | 当前是库；需编译成可执行 + `plugin-system` 启动编排 |
| 4 | **llm-gateway vault 密钥读取** | `yanxin/llm-gateway/governance.mbt` | 现在只读 `YANXIN_KEY_<REF>` 环境变量 |
| 5 | **provider.models 严格校验** | `yanxin/llm-gateway/retry.mbt` | 端点层已校验别名；候选 model 未校验 |
| 6 | **真实渠道联调（Milky）** | `yanxin/channel-gateway/milky.mbt` | 需要 LLBot / Milky.Net 协议端 |
| 7 | **ops-distribution 真机验证** | `yanxin/ops-distribution/installer/` | 当前环境无 root/systemd，只跑了 `--dry-run` |
| 8 | **人类 review** | `yanxin/tasks/todo-llm-gateway.md` | 账本最后一项 |

## 0.2 服务器自检记录（2026-11-30 重启后）

- 磁盘：`/data` 79%（清理 `_build` 后剩 1.8G）；`/tmp` 是独立 tmpfs 256M，**编译大包时要留意**
- 两个 git 仓库 `fsck` 通过，最新提交：`yanxin e4150c3` / `yanzhi 3789829`
- 重建后 `moon test`：yanxin 227 + yanzhi 25 全绿

---

## 0.3 2026-12-04 修复记录（ops-distribution 发行链路）

这一轮修的是**发行链路**上 4 个真实缺陷。它们的共同特点是：单看脚本都"能跑"，
但组合起来会让发行包在 monorepo 之后静默坏掉，或让升级永远回滚。逐条记录根因与修法。

### 缺陷 1：build-release.sh 产物路径写死，monorepo 之后失效

- **根因**：脚本写死 `_build/native/release/build/cmd/yanxin/yanxin.exe`。仓库改成 monorepo
  （`moon.work` 引入 `aoye/yanxin` 模块名）之后，真实产物在
  `_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe`，中间多了 `aoye/yanxin/`
  两级。原代码 `cp` 失败后配合 `|| true` 类的容错，会产出一个**没有 bin/yanxin 的发行包**。
- **修法**：不再写死路径，改用
  `find _build/native/release/build -type f -path '*/aoye/yanxin/cmd/yanxin/yanxin.exe'`
  定位，命中即用并打印实际路径；**找不到就 `exit 1` 报错**，明确列出搜索根目录，不再静默继续。
  `examples/config.yml` 的拷贝保持容错（该文件是可选示例，缺了不影响安装）。
- **验证**：产物存在时打印 `二进制：.../aoye/yanxin/cmd/yanxin/yanxin.exe` 并打包成功；
  把产物移走后脚本输出「错误：找不到 native 产物 ...」并以 `exit 1` 退出。

### 缺陷 2：VERSION 的 CRLF 污染发行包（隐藏最深）

- **根因**：`VERSION` 被 Windows 编辑器存成 CRLF 后，`VERSION=$(cat VERSION)` 取到的值尾部带 `\r`。
  于是 `STAGE="$DIST/yanxin-$VERSION"` 的目录名变成 `yanxin-0.1.0\r`，`tar` 顶层目录跟着带 `\r`。
  更糟的是 `verify-release.sh` 用同一个 `cat` 读 VERSION，期望路径同样带 `\r`，
  两边"自洽"，**校验照样通过**——缺陷一路藏到 install/upgrade 才炸。
- **修法**：四个脚本（`build-release.sh` / `verify-release.sh` / `install.sh` / `upgrade.sh`）
  读取 VERSION 时统一 `tr -d '[:space:]'`，把所有空白字符（含 `\r`、行尾空格）一次清掉。
  同时新建仓库根 `.gitattributes` 声明 `* text=auto eol=lf`、`*.sh text eol=lf`、
  `VERSION text eol=lf`，从源头阻止 CRLF 进仓库。已确认 `yanxin/VERSION` 本身是纯 LF（`0.1.0\n`），保持不动。
- **验证**：把 VERSION 写成 `0.1.0\r\n` 后重新打包，`tar` 顶层目录为 `yanxin-0.1.0`（`cat -A` 显示
  `yanxin-0.1.0$`，无 `^M`）；用旧逻辑手工造的同款污染包，新的 `verify-release.sh` 会明确报
  「缺少 bin/yanxin」并 `exit 1`，不再"自洽通过"。

### 缺陷 3：upgrade.sh 的 VERSION 提取永远得到 unknown

- **根因**：`VERSION=$(tar -xOzf "$PACKAGE" VERSION)` 假设 VERSION 在 tar 根目录，
  但包内实际路径是 `yanxin-<ver>/VERSION`。提取失败后 `|| echo "unknown"` 兜底，
  于是 `TARGET="$PREFIX/unknown"`，升级到错误目录，后续必然回滚。
- **修法**：先 `tar -tzf` 取第一项、`cut -d/ -f1` 得到包名前缀，再取 `<prefix>/VERSION`，
  最后 `tr -d '[:space:]'`。**取不到就 `exit 1` 报错**，删掉 `unknown` 兜底——
  宁可明确失败，也不要升级到一个叫 unknown 的目录。
- **验证**：对真实包运行新逻辑，`PKG_TOP=[yanxin-0.1.0]`、`VERSION=[0.1.0]`、
  `TARGET=/opt/yanxin/0.1.0`；同一命令旧逻辑返回 `[unknown]`、`TARGET=/opt/yanxin/unknown`。
  对缺 VERSION 的包，新逻辑提取为空并报错退出。

### 缺陷 4：upgrade.sh 解包缺 `--strip-components=1`

- **根因**：`tar -xzf "$PACKAGE" -C "$TARGET"` 会把包内那层 `yanxin-<ver>/` 一起解开，
  二进制落到 `$TARGET/yanxin-<ver>/bin/yanxin`。而脚本随后 `ln -sfn "$TARGET" "$PREFIX/current"`，
  期望的是 `$PREFIX/current/bin/yanxin` —— 该路径不存在，服务起不来，升级必回滚。
- **修法**：改成 `tar -xzf "$PACKAGE" -C "$TARGET" --strip-components=1`；
  并在切换 symlink 之前加一道 `[ -x "$TARGET/bin/yanxin" ]` 检查，缺失就回滚并 `exit 1`，
  把"解包不对"从"服务起不来的模糊故障"变成一条明确报错。
- **验证**：同一个包两种解包方式对比——无 strip 时 `ex_no_strip/` 下只有 `yanxin-0.1.0/`，
  `$TARGET/bin/yanxin` 不存在（NO）；加 strip 后 `ex_strip/` 下直接是
  `VERSION bin examples installer systemd`，`bin/yanxin` 存在（YES），
  且 `./ex_strip/bin/yanxin version --json` / `init` / `doctor` 均真实通过。

### 本轮未验证的部分（环境限制，如实记录）

- **完整 `build-release.sh` 端到端**：会触发 native 重编译（耗时 + 磁盘只剩 1.7G），
  未跑完整流程；改为在隔离目录用已有产物复现真实 tar 结构，逐段验证
  tar 结构 / VERSION 提取 / strip 解包 / 二进制可执行 / `version --json`。
  → **2026-12-06 补验：已在 workspace 真实跑通，并发现两个新缺陷，见 §0.4。**
- **`/tmp` 不能跑可执行文件**：本机 `/tmp` 是 `noexec` 的 tmpfs（`mount` 显示
  `nosuid,nodev,noexec`），所以端到端测试放在 workspace 下而非 `/tmp`。
- **install.sh / upgrade.sh 的真安装**：需要 root + systemd，当前环境没有，
  只验证了 `install.sh --dry-run` 与非 root 时的拒绝路径。

---

## 0.4 2026-12-06 真实上线记录（宿主机 systemd 直跑 + 两个新缺陷）

按运维模型（宿主机直跑、不用容器）把 V1 控制台部署到香港宿主机，**与现网旧研心并存、不替换**：

| 项目 | 值 |
| --- | --- |
| 程序目录 | `/opt/yanxin-v1/0.1.0` + `current` symlink（与 `upgrade.sh` 的布局一致） |
| 数据目录 | `/data/yanxin-v1`（根分区 98%，必须放 `/data`） |
| 运行用户 | 专用系统用户 `yanxin-v1` |
| 服务 | `yanxin-v1.service`，`enable --now`，只监听 `127.0.0.1:8790` |
| 现网旧研心 | `yanxin` / `yanxin-qqbot` / `yanxin-weixin` / `yanxin-telegram` / `ntqq-sign` **全部 active、restarts=0，未做任何改动** |

### 缺陷 5：workspace 的 `_build` 在 monorepo 根，脚本只在模块目录找

- **根因**：`build-release.sh` 里 `ROOT` = `yanxin/`（模块目录），于是搜
  `yanxin/_build/...`。但在 `moon.work` workspace 里构建时，`_build` 落在
  **monorepo 根** `yanxin-v1/_build/`，模块目录下根本没有。表现是构建成功、
  组装发行目录时却报「找不到 native 产物」。
- **修法**：两个位置都搜（`$ROOT/_build` 与 `$ROOT/../_build`），取先命中者；
  报错信息把两个搜索根都列出来。
- **验证**：真实 `./ops-distribution/scripts/build-release.sh` 跑通，
  打印 `二进制：.../yanxin/../_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe`，
  产出 tar 后 `verify-release.sh` 全项通过（version / init / doctor）。

### 缺陷 6：控制台重启必然 `Address already in use`（线上级阻塞）

- **根因**：`@socket.TcpServer(addr)` 没开 `SO_REUSEADDR`。服务 accept 过的连接关闭后，
  监听端口上留着 `TIME_WAIT` 套接字；systemd `restart` 时 bind 直接 `EADDRINUSE`，
  进程 `exit 1`，表现为「服务一起就退、8790 拒绝连接」。
  宿主机 journal 原文：`OSError("@socket.TcpServer::new(): Address already in use")`。
  这是**任何**用 systemd 管理的控制台都会踩的坑，不是环境偶然。
- **修法**：`web-console/server.mbt` 的 `serve()` 改为
  `@socket.TcpServer(addr, reuse_addr=true)`；`doctor` 的端口探测同样带上该选项
  （真正起服务时就用 REUSEADDR，探测要同口径才准：开着 REUSEADDR 仍会被**正在监听**的进程挡住，只是忽略 TIME_WAIT）。
- **验证**：连做 3 轮「curl 打一下 → `systemctl restart` → 再 curl」，
  每轮 `state=active http=200 nrestarts=0`，journal 无 address 相关报错。

### 本轮真实测试结论

- `moon check` 0 errors；`moon test` **264 passed / 0 failed**；`moon fmt --check` 干净
- 发行链：`build-release.sh` → `verify-release.sh` 全通过，宿主机 `sha256sum -c` OK
- 宿主机端到端（真实二进制、真实 systemd、真实数据目录）：
  登录 → 向导 6 步 → `completed:true / step:6 / agents:["yanzhi"]` → `/` 返回 200 → 总览 `agents:1`
- 首次启动的初始密码：控制台日志 + `<data-dir>/initial-admin.txt`（0600）双份，
  规避 `println` 行缓冲在重定向/sd-journal 下丢失「只打印一次」的密码

### 仍未做的

- ~~**公网暴露**~~ → **2026-12-06 已开**，见下节。
- `install.sh` / `upgrade.sh` 的真安装：宿主机这次是手工按同样布局部署的，
  没有走 `install.sh`（它会写 `/opt/yanxin` 并重启 `yanxin.service`，
  会顶掉现网旧研心）。V1 的服务名、目录、端口都与旧研心隔离。

### 公网入口（2026-12-06 开通）

| 项目 | 值 |
| --- | --- |
| 地址 | **https://v1.suotianyi.top** |
| DNS | Cloudflare A 记录（灰云）→ `152.175.246.20` |
| 证书 | Let's Encrypt（acme.sh webroot 模式，ec-256），有效期至 **2027-03-06**，acme.sh cron 每 6 小时检查、自动续期 |
| 外层认证 | **Basic Auth**（`auth_basic`，htpasswd 在 `/opt/1panel/www/sites/v1.suotianyi.top/.htpasswd`） |
| 反代 | OpenResty（1Panel，host 网络模式）→ `proxy_pass http://127.0.0.1:8790`，带 WebSocket Upgrade 头 |
| 配置 | 容器内 `/usr/local/openresty/nginx/conf/conf.d/v1.suotianyi.top.conf` |
| 日志 | `/opt/1panel/www/sites/v1.suotianyi.top/log/{access,error}.log` |
| 凭据落盘 | `/data/yanxin-v1/public-access.txt`（0600，含 Basic Auth 与应用内 admin 初始密码） |

验证口径（三信号齐全）：无认证 `401` → 带认证 `200` → 反代上游 `/api/wizard` 返回真实 JSON；
真实浏览器（agent-browser）经公网 HTTPS 完成 Basic Auth → 应用登录 → 强制跳 `/wizard` 六步表单渲染，
截图见 `/data/dsh/home/v1-wizard.png`。

注意：Basic Auth 是**外层**门，应用内还有自己的 admin 登录与 `HttpOnly` 会话；
终端 WS（`/ws/terminal`）同样走这条反代，Upgrade 头已配。

---

## 0.5 2026-12-06 控制台补齐：初始化能配、页面能写

用户上线后反馈「进得去但什么都做不了」：初始化没法设、连接与模型加不上下游、
能力/定时/任务/对话全是「暂无数据」。这一轮把控制台从"只读壳"补成"能配置能写入"。

### 1) 首次初始化真的能设了

- **根因**：`yanxin console` 首次启动会**自动生成**随机管理员密码，于是向导第 1 步
  「设置管理员密码」永远被跳过，用户只能去日志/文件里翻密码，体验上等于"不能设置"。
- **改法**：首次启动不再自动建管理员。没有管理员时 `/` 直接 302 到 `/wizard`，
  `/wizard` 与 `POST /api/wizard {step:admin}` 在"无管理员"状态下允许未登录访问；
  设完密码立刻发会话 cookie 自动登录。终端场景留后门：
  `yanxin console --admin-password <pw>` 可直接预置。

### 2) 向导加了「接入模型上游」一步（现在 7 步）

`admin → agent → model → pack → channel → world → complete`。
model 步写 `<data-dir>/config.yml` 的 `llm.providers`，用的就是网关自己的解析器校验，
校验不过不落盘。没有上游时对话必然 `no_provider`，所以这一步是"能聊天"的前提。

### 3) 连接与模型：真正能加上游

- 新增 `GET/POST/DELETE /api/providers`（`providers.mbt`），读写 `config.yml`：
  读成 JSON → 改结构 → `moonyaml` 序列化 → **原子写**（临时文件 + rename）。
  每次写完都用 `@llm-gateway.parse_gateway_config` + `validate_references` 回读校验。
- 密钥只存 `key_ref`（vault 引用名），明文密钥由 `looks_like_secret` 拒绝。
- 页面映射修正：`连接与模型` 之前指向 `/api/accounts`（渠道账号），现在指向 `/api/providers`。

### 4) 其余页面的数据来源补齐

| 页面 | 之前 | 现在 |
| --- | --- | --- |
| 能力 | 查 `plugins` 表（永远空） | 扫 `<data-dir>/plugins/*/manifest.json`，显示 5 个官方插件与 `has_sidecar` |
| 定时 | `scheduled_jobs` 表不存在 | 控制台启动时跑 scheduler 迁移；页面可直接新增 cron/interval/once |
| 任务 | 只读、表不存在 | 跑 agent-engine 迁移；`POST /api/tasks` 新建、`POST /api/tasks/cancel` 取消 |
| 对话 | 只列表 | 新增发消息表单（`POST /api/chat/send`），需要先配上上游 |
| 记忆 | 表不存在 | 跑 memory 迁移（含 FTS5） |
| 文件 | 硬编码空数组 | `GET /api/files?path=`，带路径围栏浏览数据目录 |
| 日志 | 查不存在的 `logs` 表 | 改为 tail `<data-dir>/logs/*.log`；向导/建任务会写 JSON 行留痕 |

### 5) 迁移口径统一

控制台启动时一次性跑 7 个模块的迁移（console / agent-engine / channel / scheduler /
plugin-system / memory / usage）。配合 `migrations.mbt` 的**按 name 判重**，
多模块都从 version=1 起步也不会互相跳过。

### 验证

- `moon check` 0 errors；`moon test` **266 passed / 0 failed**；`moon fmt --check` 干净
- 宿主机真实跑一遍全新数据目录：`/` → 302 `/wizard` → 未登录设管理员（200 + cookie）
  → 7 步全过（含 model）→ `/` 200 → `/api/providers` 有值 → `config.yml` YAML 正确
  → `/api/plugins` 返回 5 个插件 → `/api/logs` 有留痕 → 任务/定时新增后列表可见
- 浏览器实测（agent-browser）：连接与模型有「添加上游」表单、能力列出 5 个插件、
  定时有新增表单；截图 `page-connection.png` / `page-capability.png` / `page-scheduler.png`

### 仍未做（如实记录）

- 「对话」需要真实上游 + `YANXIN_KEY_<KEY_REF>` 环境变量才能跑通；没有真实 key 时
  发送会返回 `no_provider` / 上游错误，这是配置问题不是 bug。
- 任务只有 pending 记录，没有执行器（等 agent-engine 的任务队列接上）。
- 插件 `has_sidecar=false`：五组插件仍是库，sidecar 二进制还没构建。

---

## 0.6 2026-12-11 API Key 直接粘贴、加密保存（不再要求用户改环境变量）

用户反馈：连接与模型表单里只有 `key_ref（vault 引用名，别填明文密钥）`，
真实密钥还得自己去改 systemd 环境变量——普通用户根本不会这么做。
这一轮把「填 key」变成控制台里的一等公民。

### 改了什么

1. **表单直接收 API Key**：连接与模型、向导 model 步的 `key_ref` 输入框
   换成 `API Key（粘贴后加密保存，不回显）` 密码框。`key_ref` 变成内部概念，
   不填时自动取 `<上游名>_key`，用户不需要知道它。
2. **加密落盘**（`web-console/keys.mbt`）：key 写进 `<data-dir>/secrets.vault`
   （复用 `foundation/secrets` 的 AES-256-GCM Vault）；`config.yml` 只留引用名。
   Vault 主密码自动生成随机主密钥存 `<data-dir>/vault.key`（0600），用户无感。
   **安全边界如实说明**：这层加密防的是 vault 文件单独泄露（备份/误传），
   不防拿到整个数据目录的人——主密钥和 vault 同目录，单用户本地控制台的取舍。
3. **解析优先级**：`YANXIN_KEY_<REF>` 环境变量 > vault > `YANXIN_KEY` 全局。
   环境变量优先，systemd/Docker 注入仍可覆盖本地存储。
4. **修了一个真 bug**：`chat.mbt` 之前给 `run_once` 传的是 `fn(_ref) { "" }`——
   控制台对话**永远不带 Authorization**，就算配好环境变量也必然 401。
   现在先把所有上游的 key 解析进表（vault 读取是 async，闭包是同步），再查表。
   `gateway.mbt` 的 `lookup_key` 同样接上 vault 回退。
5. **保存上游自动补 `default` 模型别名**：对话走 `LoopConfig::new("default")`，
   没有别名必然 unknown_model。保存时若缺 default 别名，自动指向该上游第一个模型。
6. **删除上游联动**：摘掉别名里引用它的候选（摘空的别名整个删，避免网关
   `validate_references` 因悬空引用拒载），配置落盘成功后再删 vault 里的 key。
7. **列表显示 `has_key`**：只报「已配置/未配置」布尔，**永不回显密钥本身**。
   没填 key 且无存量 key（env/vault 都没有）时拒绝保存并提示填写。

### 验证

- `moon check` 0 errors；`moon test` **271 passed / 0 failed**；`moon fmt --check` 干净
- 新增测试：vault 往返一致、**密文里找不到明文**、env 优先于 vault、全局兜底、
  save_provider 带 key → has_key/default 别名/config 无明文、删上游联动删 key、无 key 拒存
- **假上游回声测试**：fake server 把收到的 `Authorization` 头原样当回复内容返回，
  `send_message` 走完整链路后断言 content == `Bearer <粘贴的密钥>`——
  证明「粘贴 → 加密 vault → 解析 → 请求头」整条链真的通了
- 宿主机部署后浏览器实测：表单是密码框、保存后列表 has_key=true、
  `secrets.vault` 落盘且 grep 不到明文、`config.yml` 只有引用名

---

## 0.7 2026-12-11 协议选择 + 发现模型勾选（对齐账号池面板）

用户拿账号池/网关管理面板作参照，指出连接与模型表单缺两样东西：
「请求模型列表来勾选要添加的模型」和「选择协议」。这一轮补上。

### 改了什么

1. **协议字段**：`ProviderConfig` 增加 `protocol`（缺省 `openai`）。
   表单加「协议」下拉：OpenAI 兼容 / Anthropic。写进 `config.yml` 并可读回。
2. **发现模型**（`llm-gateway/models.mbt`）：`list_models(base_url, key, protocol)`
   调上游 `GET {base}/models`，按协议带不同鉴权头——
   openai 用 `Authorization: Bearer`，anthropic 用 `x-api-key` + `anthropic-version: 2023-06-01`。
   解析 `{data:[{id}]}`（也兼容裸数组）。非 200/超时/网络失败映射成 `LlmError`。
3. **发现接口**：`POST /api/providers/discover`（`discover_models`）。
   key 来源：优先本次粘贴的 api_key，没填则按 key_ref 走 env/vault——
   「先填 key 再发现」和「已存上游重新发现」都支持。
4. **前端勾选**：连接与模型表单加「发现模型」按钮 → 拉列表渲染成复选框，
   勾选自动同步进「模型」输入框（逗号分隔）；已选模型预勾选；也可手动输入。
   协议下拉、密码框、复选框样式都补进 base_style。

### 边界（如实说明）

- **对话适配器目前仍是 OpenAI 兼容形状**（`chat_once`/`build_chat_body`）。
  协议字段已持久化、发现模型已按协议区分鉴权，但选 Anthropic 后**真正聊天**
  还需要一个 Anthropic messages 适配器（请求/响应形状不同），这是下一步，
  不在本轮假装已完成。用户的上游 `api.suotianyi.top/v1` 是 OpenAI 兼容，不受影响。
- 参考面板里的「调度优先级/最大并发/网关代理/备注」本轮未做，只取了用户明确点名的两项。

### 验证

- `moon check` 0 errors；`moon test` **279 passed / 0 failed**；`moon fmt --check` 干净
- 新增测试：parse_model_ids 三种形状、openai 发现走 GET /v1/models + Bearer、
  anthropic 发现走 x-api-key + version 头、401→Auth、discover 用现填 key / 用 vault key /
  空 base_url 拒、protocol 持久化读回
- 宿主机部署后浏览器实测：协议下拉渲染、点「发现模型」出复选框、勾选同步模型框

---

## 0.8 2026-12-11 四个协议端全量实现（OpenAI / Responses / Anthropic / Gemini）

用户要求「制作不同的协议端，包括谷歌和 OpenAI 新协议」。这一轮把 §0.7 留下的
「聊天适配器仍是 OpenAI 形状」边界补掉：四种协议都能真正聊天 + 发现模型。

### 协议矩阵

| 协议 | 聊天端点 | 鉴权头 | 发现端点 | 响应形状 |
| --- | --- | --- | --- | --- |
| `openai` | POST {base}/chat/completions | Bearer | GET {base}/models | choices / data:[{id}] |
| `openai-responses` | POST {base}/responses | Bearer | GET {base}/models | output items / data:[{id}] |
| `anthropic` | POST {base}/messages | x-api-key + anthropic-version: 2023-06-01 | GET {base}/models | content 块 / data:[{id}] |
| `google` | POST {base}/models/<model>:generateContent | x-goog-api-key | GET {base}/models | candidates / models:[{name}] |

别名也认：`gemini`→google、`claude`→anthropic、`responses`→openai-responses；
未知协议保存时直接拒绝（`is_known_protocol`），配置里只存规范名。

### 架构：网关对外仍是 OpenAI 兼容，对上游说原生协议

- `llm-gateway/protocol.mbt`：`Protocol` 枚举 + parse/name/校验。
- `llm-gateway/messages.mbt`：OpenAI 形状消息的共享读取助手（role/文本/tool_calls）。
- `responses.mbt` / `anthropic.mbt` / `gemini.mbt`：各协议的请求构造 + 响应解析 + SSE 归一。
  - Responses：messages→input items，system→developer，tool→function_call_output，
    max_tokens→max_output_tokens，tools 拍平；usage 读 input_tokens/output_tokens。
  - Anthropic：system 抽顶层，max_tokens 必填（缺省 4096），tool 结果→tool_result 块，
    assistant.tool_calls→tool_use 块；stop_reason 映射 end_turn→stop / max_tokens→length。
  - Gemini：base 缺版本段自动补 /v1beta，模型名在 URL；assistant→role:model，
    system→systemInstruction，采样参数→generationConfig，tools→functionDeclarations；
    functionCall 归一成 OpenAI tool_calls（生成 call_N 占位 id）；usageMetadata 读 token。
- `dispatch.mbt`：chat_endpoint / parse_reply / normalize_stream_payload / models_* 分发。
- `chat_once` / `chat_stream` 增加可选 `protocol~`（缺省 openai，向后兼容）；
  `chat_with_route` / `chat_with_route_stream` / `chat_with_retry` 传 `provider.protocol`。
- **流式归一**：非 OpenAI 协议的 SSE 事件转成 OpenAI 形状分片
  （responses.output_text.delta / content_block_delta / Gemini 流式块），
  agent-engine 与网关 HTTP 层零改动。工具调用增量也归一（单工具 index 0）。
- 模型发现：google 去 `models/` 前缀、按 supportedGenerationMethods 过滤掉 embedding 类。
- 控制台：保存/发现都校验协议；向导 model 步也带协议下拉；
  前端 `fieldInput` 统一渲染真 `<select>`（之前协议"下拉"其实是文本框），
  四选项 + 按协议切换 base_url 示例提示。

### 验证

- `moon check` 0 errors；`moon test` **311 passed / 0 failed**（+31）；`moon fmt --check` 干净
- 纯函数测试：四协议请求体形状 / 响应解析 / 流式事件归一 / google 模型过滤 / 别名与校验
- 假上游端到端（真实 HTTP）：四协议 chat_once 各走对路径与鉴权头；
  anthropic SSE 归一聚合；chat_with_route 按 provider.protocol 选协议；google/responses 发现
- **真二进制冒烟**：发行包解包 → init → console → 向导（model 步 protocol=google）→
  发现返回 gemini-2.0-flash/pro（embedding 被过滤）→ 对话回 `google-ok:你好`；
  同一上游依次切 anthropic / openai-responses / openai，分别回对应前缀回声，
  假上游日志核对路径与头全部正确
- 浏览器实测：协议真下拉四选项、按协议切 base_url 提示、google 发现勾选同步模型框
  （截图 page-protocols.png）
- 宿主机部署：sha256 校验 → 原子换 bin → restart，active / NRestarts=0；
  公网无凭据 401、正确 Basic Auth 200、discover 路由 401（存在）对照未知路由 404；
  现网其它 5 个研心服务未动；测试实例与临时文件已清理

### 边界（如实说明）

-  embeddings 仍只走 OpenAI 兼容形状（Gemini embedContent 未接）。
-  流式工具调用增量按单工具（index 0）归一；并行多工具调用的流式聚合未做。
-  Google/Anthropic/Responses 的验证 against 假上游（形状按官方文档构造），
  没有真实三家 API key 做实测；用户的 OpenAI 兼容上游不受影响。
-  参考面板的「调度优先级/最大并发/网关代理/备注」仍未做。

---

## 0.9 2026-12-11 修终端页 not_found + PTY 真实可用

用户手机截图：终端页报「请求失败：not_found」。根因有两层，都修了。

### 缺陷 1：终端页没有前端实现，show() 去请求不存在的 REST 端点

`show(page)` 对每个页都 `GET /api/<resource>`，但终端的后端是 **WebSocket**
（`/ws/terminal`），根本没有 `/api/terminal` 路由 → 404 not_found。
修：`show()` 对 `terminal` 特判，直接渲染 `renderTerminal()`（WS 终端 UI：
连接/发送/断开 + 输出区 + 轮询 read），不再发 REST 请求；离开页面时
`window.__termCleanup` 清理 WS 与轮询防泄漏。

### 缺陷 2：WS `spawn` 响应没包 `{ok,data}` 信封

其它 op 都回 `json_ok(...)`，唯独 spawn 直接回裸 `{id,pid}`，前端按 `ok`
字段判断会误报「失败：unknown」。修：spawn 成功包 `json_ok(created)`，
失败 `json_error("spawn_failed")`。

### 缺陷 3（最深）：PTY master 走异步事件循环读写不可靠

修好前两层的表象后，交互输入仍无回显。用 C 探针在宿主机验证 OS 层 PTY
完全正常（write rc=18、有回显），而 MoonBit 探针挂起 → 定位到
`@raw_fd.RawFdStream`（epoll 事件循环）对 PTY master 这种字符设备的调度不可靠。
修：`pty.c` 新增 `yanxin_pty_write`/`yanxin_pty_read`（非阻塞裸 read/write，
EAGAIN→0/部分写），`PtySession::write/read_some` 改走这两个 FFI，移除
`RawFdStream` 字段与 `raw_fd` 依赖。终端本就是「轮询读 + 同步写」模型，
非阻塞裸 IO 正好匹配。`read_some` 语义变为「本轮无数据返回 None」，
据此把 `pty_test.mbt` 的读循环改成带休眠轮询（不能见 None 就 break）。

### 验证

- `moon check` 0 errors；`moon test` **313 全绿**；`moon fmt --check` 干净
- 新增：前端终端特判标记测试；真 WS 协议测试（未认证 401 / read 空串 /
  unknown_op / spawn 必带 ok 字段）
- C 探针 + MoonBit 探针在宿主机对照：修复后 `READ0` 有回显+输出、不再挂起
- 宿主机临时实例（yanxin-v1 用户）浏览器实测：终端页渲染 → 连接（term-1/pid）
  → `echo TERMINAL_$((6*7))` 回 `TERMINAL_42` → 断开「已断开」→ 切页清理
  （截图 page-terminal.png）
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 数据目录 / 隧道 / 探针全部清理

### 边界

-  终端以 systemd 服务用户（yanxin-v1）身份跑 bash，受 `ProtectSystem=strict`
  与 `ReadWritePaths` 约束，这是设计内的安全边界。
-  本地开发沙箱禁 openpt（EACCES），PTY 测试自动跳过；真实验证在宿主机做。

---

## 0.10 2026-12-11 Agent 与人格：Web 端新建 / 编辑 / 管理（补齐约定）

用户截图：「Agent 与人格」页只有只读表格。按 SPEC-web-console 约定
（「配置模式改 Agent 人格文件即时生效」「Agent CRUD / 人格文件读写」），
补齐 Web 端新建、编辑人格、重命名、删除。

### 后端（新增 `web-console/personas.mbt`）

- `create_agent`：改走 `@agent-engine.Agent::create`（建人格目录 + 三件套
  AGENTS.md/SOUL.md/USER.md + 写库），替换原先只写库不建文件的 raw INSERT。
- `read_persona` / `write_persona`：人格文件读写，白名单
  （AGENTS.md/SOUL.md/USER.md/boot.md）+ `resolve_workspace_path` 路径围栏；
  保存即生效（下一轮对话 `persona_text` 读取）。
- `rename_agent` / `delete_agent`：重命名；删除删库行 + 递归删人格目录。
- 路由：`GET/POST /api/agents/persona`、`POST /api/agents/update`、
  `POST /api/agents/delete`（精确匹配优先于 `/api/agents` 前缀）。

### 前端

- 「新建 Agent / 人格」表单（id + name）。
- 「管理 Agent / 人格」卡：Agent 下拉 + 人格文件下拉 + 深色编辑区 +
  保存人格 / 重命名 / 删除（删除带 confirm）。切换即加载对应文件。
- 补深色样式（`#persona-content` 等），编辑区不再白底。

### 验证

- `moon check` 0 errors；`moon test` **314 全绿**；`moon fmt --check` 干净
- 新增 personas 测试：新建生成三件套、读写读回、重命名、删除删目录、
  白名单外/越界/未知 Agent 拒绝（HTTP 级，防漏分发臂）
- 修复一个既有测试竞态：keys 两个测试共享全局 `YANXIN_KEY` 环境变量在并行下
  竞态，把「无 key 拒绝」并入 env 测试内串行执行
- 宿主机临时实例浏览器实测：新建 yanzhi2 → 编辑 SOUL.md 保存 → 切走切回读回
  一致 → 重命名 → 删除 todel；磁盘 SOUL.md 内容核对一致（截图 page-agents.png）
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 数据目录 / 隧道已清理

### 边界

-  人格文件白名单只开放四件；其它工作区文件走「文件」页。
-  删除 Agent 会连人格目录一起删，不可恢复（UI 有 confirm）。

---

## 0.11 2026-12-11 移动端侧边抽屉（滑入 / 滑出）+ SPEC 更新

用户手机截图：旧移动端把导航摊成顶部整块，占满纵向空间。改为 off-canvas
侧边抽屉：点「☰」平滑滑入、再点 / 点遮罩 / 选中某页滑出。桌面布局不变。

### 实现（shell.mbt + server.mbt，纯 CSS/原生 JS）

- 顶栏加 `#nav-toggle`（☰，桌面 `display:none`）；body 加 `#scrim` 遮罩。
- ≤760px：`.sidebar` 改 `position:fixed` + `translateX(-105%)` 默认屏外，
  `.sidebar.open` 滑入（.25s 过渡），宽 270、可滚动、z-index 高于遮罩；
  `.scrim.on` 显示半透明遮罩，点击关闭。
- JS：`openNav/closeNav` 切换 class；☰ 切换、遮罩点击关闭、导航选中后关闭。
  登录 / 向导页无侧边栏，JS 以存在性守卫跳过。

### SPEC 更新（SPEC-web-console.md）

- 用户故事加移动端抽屉一条；shell.mbt 结构注释补「移动端侧边抽屉」。
- 新增「响应式 / 移动端（侧边抽屉）」小节描述断点与交互。
- Success Criteria #5 补「移动端侧边抽屉可滑入/滑出」。
- Out of Scope：原「移动端适配（先桌面）」改为「深度适配（手势/PWA/横屏）deferred，
  基础抽屉已实现」。

### 验证

- `moon check` 0 errors；`moon test` **315 全绿**；`moon fmt --check` 干净
- 新增 shell 抽屉回归测试（☰/遮罩标记、滑入滑出 CSS、JS 接线）
- 浏览器 390×844 实测：默认 sidebar 屏外（left≈-283）→ 点 ☰ 滑入（left 0 + 遮罩）
  → 点导航滑出并切页；1280 宽桌面 sidebar 静态 220px、☰ 隐藏
  （截图 page-mobile-open.png / page-mobile-closed.png）
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 数据目录 / 隧道已清理

---

## 0.12 2026-12-11 移动端宽表改卡片式（消除横向溢出）

用户手机截图：连接与模型等页的宽表（name/base_url/key_ref/models/has_key/protocol）
撑出横向滚动，整页左移、卡片被裁。改为移动端卡片式。

### 实现

- `renderTable`（server.mbt）双结构：桌面 `<table class="tbl">` + 移动
  `<div class="cards">`（每行一张 `.card.row-card`，键值纵向堆叠 `.kv`，长值
  `word-break:break-all` 换行）。
- CSS：`.cards{display:none}` 桌面；≤760px `.tbl{display:none}.cards{display:block}`；
  `body{overflow-x:hidden}`、`.main{min-width:0}` 兜底；`.card{overflow-x:auto}`
  让桌面超宽表在卡片内滚动而不撑破页面。

### 验证

- `moon check` 0 errors；`moon test` **315 全绿**；`moon fmt --check` 干净
- shell 回归测试补卡片标记 / CSS 断言
- 浏览器 390×844 实测：连接与模型页 `.cards` 显示 / `.tbl` 隐藏、1 张行卡、
  `scrollWidth==innerWidth==390` 无横向溢出（截图 page-mobile-cards.png）；
  1280 宽桌面 `.tbl` 显示 / `.cards` 隐藏
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 数据目录 / 隧道已清理；SPEC 响应式小节同步补充

---

## 0.13 2026-12-11 对话页重做为聊天界面 + 真·流式输出

用户不满旧对话页（一个表单 + 会话裸表），参照主流聊天 App 要求：气泡消息流 +
底部输入条，且要**流式输出**。重做并实现端到端真流式。

### 后端

- `llm-gateway/streaming_cb.mbt`：`chat_stream_cb` / `chat_with_route_stream_cb`
  用 `@http.post_stream` **增量**读上游 SSE，边读边回调（旧 `chat_stream` 是
  整包读完后回放，非真流式）。按协议归一化分片。
- `agent-engine.run_stream` 改走 `chat_with_route_stream_cb`，on_chunk 实时触发。
- `web-console/chat.mbt` `stream_message`：同 send_message 的会话/key 解析，走 run_stream。
- `web-console/server.mbt` `serve_chat_stream`：`POST /api/chat/stream`，认证+CSRF 后
  以 SSE 推送；同步 on_chunk 推入 `@aqueue` 异步队列，消费者循环写 `delta` 帧并
  **每帧 flush**（不 flush 会攒到结束才发，表现为假流式），结束发 `done`/`error`。

### 前端

- `renderDialogue` 替换旧 `renderChat`：气泡流（用户右金/助手左深）+ 底部输入条
  （Enter 发送）+ Agent/对端选择 + 新对话；fetch ReadableStream 解析 SSE 逐字追加；
  切页回来用 `/api/sessions/messages` 恢复历史。

### 验证

- `moon check` 0 errors；`moon test` **316 全绿**；`moon fmt --check` 干净
- 新增 `chat_stream_cb` 增量回调测试 + shell 聊天/流式标记测试
- 宿主机假流式上游（每 90ms 吐 2 字）浏览器实测：气泡 t0.5「你好」→ t0.9 半句 →
  t1.4 全文，确认真逐字；切页回来历史恢复（截图 page-chat.png）
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 假上游 / 数据目录 / 隧道已清理；SPEC 对话页 / API / 成功标准同步

### 边界

-  流式不支持工具调用（run_stream 语义，上游 tool_calls 只计数不执行）。
-  附件 / 模式切换 UI 仍未做（SPEC  deferred）。

---

## 0.14 2026-12-12 思维链可折叠显示（DeepSeek 式）+ 持久化

用户要求思维链也显示，且像 DeepSeek 一样可折叠（「已思考（用时 N 秒）」+ 展开箭头）。

### 实现

- `llm-gateway`：`StreamDelta` 增加 `reasoning`；`delta_of` 兼容
  `reasoning_content`/`reasoning`/`reasoning_text`。各协议归一化把 thinking 映射成
  `delta.reasoning_content`（Anthropic thinking_delta / Gemini thought parts /
  Responses reasoning_*_text.delta）。`chat_stream_cb`/`chat_with_route_stream_cb`
  增加 `on_think` 回调分流思维链。
- `agent-engine.run_stream` 增加 `on_think`，累积思维链并在助手消息落库后
  `UPDATE messages SET reasoning`（旧库无列静默跳过）。
- 迁移：新增 `agent_engine_reasoning_migration`（v2，ALTER messages ADD reasoning），
  注册进 console 迁移列表；旧库按 name 去重不会重跑 init，故用独立迁移补列。
- `web-console`：`stream_message`/`serve_chat_stream` 推 `think` 帧；
  `handle_session_messages` 返回 reasoning（旧库无列回退不带它的查询）。
- 前端：助手气泡内 `<details class="think">`，思考时展开、开始回答自动收起并写
  「已思考（用时 N 秒）」，可手动展开；历史恢复同样渲染。

### 验证

- `moon check` 0 errors；`moon test` **319 全绿**；`moon fmt --check` 干净
- 新增：delta_of 三字段提取、cb 思维链/内容分流、run_stream reasoning 落库、
  shell 折叠标记测试
- 宿主机假上游（先 reasoning 后 content）浏览器实测：思考时展开 → 回答后收起
  「已思考（用时 1 秒）」→ 手动展开/收起 → 切页回来历史仍带思维链
  （截图 page-think.png / page-think-open.png）
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 假上游 / 数据目录 / 隧道已清理；SPEC 对话页小节同步

### 边界

-  思维链时长为前端计时（首 think 到首 delta），非上游精确耗时。
-  旧库需跑一次迁移才有 reasoning 列；未迁移前思维链不落库但实时显示不受影响。

---

## 0.15 2026-12-12 文件管理器：浏览 / 预览 / 编辑 / 新建 / 删除

用户要求文件页做成文件管理器，可预览和编辑。旧文件页只列名字。

### 实现

- 后端 `files.mbt`：`list_files` 带 `is_dir`（readdir 探针）；新增
  `write_file`/`make_dir`/`delete_path`，全部经 `resolve_workspace_path` 路径围栏。
- `console_actions.files_action`（read/write/mkdir/delete）+ 路由
  `GET /api/files/read`、`POST /api/files/write|mkdir|delete`。
- **修了一个真 bug**：`query_param` 不做 percent-decode，嵌套路径 `agents%2Ffmtest`
  原样进围栏导致「读取失败」。新增 `url_decode`（%XX→字节、+→空格、UTF-8 多字节）
  并用于 `query_param`（惠及 memories/sessions/persona 等所有查询参数）。
- 前端 `renderFiles`：路径条 + 上级/新建文件/新建文件夹；目录优先列表（目录/文件
  徽标，不用 emoji 以免手机字体缺字成方框）；点目录进入、点文件打开编辑区
  （保存/删除/关闭）。

### 验证

- `moon check` 0 errors；`moon test` **321 全绿**；`moon fmt --check` 干净
- 新增：写/读/建目录/删除 + is_dir + 越界拒绝、url_decode（%2F/中文/+）测试
- 宿主机浏览器实测：根目录列表 → 进 agents → 进 fmtest（嵌套解码正常）→ 预览
  t.txt → 编辑 config.yml 保存读回一致 → 新建文件夹/文件 → 删除 → 上级
  （截图 page-files.png）
- 生产部署 active / NRestarts=0；公网无凭据 401、正确 Basic Auth 200；
  临时实例 / 数据目录 / 隧道已清理；SPEC 文件管理器小节 + API 行同步

### 边界

-  浏览范围是数据目录（data_dir），非任意系统路径；围栏禁越界。
-  目录删除在后端有（delete_path），UI 目前只暴露文件删除；二进制文件以文本载入
  可能乱码，未做二进制只读保护。

---

## 0.16 2026-12-12 把旧研心的人格搬进研心 v1

用户要求把旧研心（yanxin）的人格迁到 v1。排查发现 `/app/persona/*.md` 仍是
**出厂模板（TODO 占位）**；真正的个人化人设沉淀在旧研心的 ReMe 记忆摘要
（`/data/reme/digest/personal/`）。据此按正典整理成 v1 的三件套：

| v1 文件 | 内容 |
| --- | --- |
| `SOUL.md` | 小研本体：定名/来历（aoye 手写角色）/形象（黑发白衬衫四叶草）、性格、说话纪律、边界 |
| `USER.md` | 与主人：aoye=「笨蛋爸爸」、姑姑线程称呼地图、判断日程/情绪前提、身份分层 |
| `AGENTS.md` | 会话触发（群聊叫名字才接）、外部动作先问、说话硬约束 |
| `world.yml` | 旧 `persona/world.md` 的世界：一间房 + 窗外街道 |

来源摘要（persona-anchors / handwritten-persona / companion-trait-canon /
dyad-canon / speech-style / boundaries / address-map 等）与旧模板原文一并
归档在 `<data-dir>/agents/yanzhi/persona-src/`；迁移说明在同目录 `MIGRATION.md`。

### 验证

- 旧目录先备份到 `/data/yanxin-v1/backups/persona-pre-migrate-<ts>/`
- 文件 `chown yanxin-v1`、权限 600（world.yml 644）；服务用户可读
- 临时实例装同一套文件 + 假上游：`POST /api/chat/send` 后，假上游收到的
  请求体确实包含「小研」「笨蛋爸爸」→ 人格真实进入模型 system messages
- 浏览器实测「Agent 与人格」页能读到并编辑这三个文件（截图 page-persona.png）
- 生产 active / NRestarts=0；公网 401/200；临时实例 / 假上游 / 隧道已清理

### 未迁移（有意，已在 MIGRATION.md 写明）

- **亲密层**：旧系统按成年线与「私聊 + 亲密意图」门控，单独 opt-in；不并入通用人格。
- **记忆（ReMe / 日记 / 群聊记录）**：属记忆后端，v1 记忆后端独立，本次不迁。
- **群聊渠道**：v1 目前只有 Web 对话，触发词/群聊纪律作为行为约定保留。

---

## 0.17 2026-12-12 MCP 能力 + 管理面板，A2A 能力（服务端 + 客户端）

用户要求：MCP 能力要有管理面板，A2A 也要安排。这一轮把两条外部能力通道打通，
并且**真的接进对话工具链**（不是只有面板）。

### MCP

- 传输：在原有 stdio 客户端之外，新增 **Streamable HTTP**（`tool-runtime/mcp_http.mbt`）：
  POST JSON-RPC，兼容 `application/json` 与 `text/event-stream` 响应，
  记住 `Mcp-Session-Id` 并在后续请求带上。
- 配置：`config.yml` 的 `mcp.servers`（name / transport / command / args / url /
  headers / enabled / risk），解析与回显在 `tool-runtime/mcp_config.mbt`；
  **header 值不回显**，避免密钥出现在页面。
- 面板：连接与模型页新增「MCP Servers」卡片，支持保存 / 删除 / **测试**
  （真连一次拉 `tools/list`，回显工具名）。
- 接线：对话时按配置连接并注册成 `mcp.<server>.<tool>` 工具，风险等级取配置。

### A2A（新包 `yanxin/a2a`）

- 服务端：`GET /.well-known/agent-card.json` + `POST /a2a`（JSON-RPC 2.0）。
  `message/send` 复用 `stream_message` 跑一轮 Agent 回文本；`message/stream`、
  `tasks/*` 明确回 -32601（能力位如实报 `streaming:false`）。
- 鉴权：机器调用用共享 token（`config.yml` 的 `a2a.token`，首次自动生成），
  请求带 `x-a2a-token`，或控制台会话 Cookie；缺 token 401。
- 客户端：`fetch_agent_card` / `send_message`；远端 Agent 注册成
  `a2a.<name>.send` 工具。
- 面板：连接与模型页新增「A2A 远端 Agent」卡片（增删改查 + 测试拉卡片 +
  显示 token + 本机端点提示）。

### 底层前置改造

- `agent-engine` 的 `ToolHandler` 改为 **async**：MCP（进程/网络）与 A2A（HTTP）
  这类工具才注册得进来；`RegisteredTool` 增加 `parameters`（JSON Schema）。
- `run_stream` **支持工具调用**：流式分片里的 `tool_calls` 由
  `llm-gateway.merge_tool_call_deltas` 按 index 合并，过审批门执行，
  结果作为 tool 消息继续下一轮；`on_tool` 回调让前端显示「调用工具：xxx」。
- `ToolBundle.close` 显式关闭 MCP 客户端；`McpClient` spawn 改
  `no_wait=true`——默认 false 时任务组会等子进程退出，A2A 请求会**挂住**
  （实测复现并修复）。

### 验证

- `moon check` 0 errors；`moon test` **332 全绿**（+11）；`moon fmt --check` 干净
- 新增测试：MCP 配置解析 / header 不回显、MCP HTTP 往返（initialize 会话头 +
  tools/list + call_tool）、A2A 卡片往返与文本抽取、A2A 配置解析、
  面板 CRUD（保存/列表/删除/非法参数 400/token 生成稳定）、
  A2A 服务端 message/send 跑通 Agent、capabilities 注册 a2a 工具
- 宿主机实测（临时实例 + 假上游）：
  - MCP stdio 真连：面板「测试」返回「工具 2 个：echo, add」
  - 端到端工具调用：假模型发起 `mcp.echo.echo` 分片调用 → 服务端合并 →
    真执行 MCP 工具（回声 `hi-from-model`）→ 工具结果回灌 → 流式输出最终答复
    （SSE 帧：`event: tool` → `event: delta` → `event: done`）
  - A2A：Agent Card 200；无 token 401；带 token `message/send` 返回
    `{"result":{"kind":"message",...}}`
- 生产：部署后 active / NRestarts=0；公网 `/.well-known/agent-card.json` 200
  （在 Basic Auth 之后），无凭据 401
- 临时实例 / 假上游 / MCP 假服务 / 数据目录 / 隧道已清理

### 边界

- A2A 只做同步文本：流式、任务（tasks/*）、push notification 未实现，能力位如实为 false。
- MCP 工具与 A2A 工具每次对话临时连接（stdio 子进程随请求生灭），没有常驻连接池；
  高并发场景下会有启动开销。
- A2A 服务端默认打到「第一个 Agent」；多 Agent 路由待细化。
- 远端 A2A Agent 的回复一律当数据，不当指令执行。

---

## 0.18 2026-12-12 上游（账号池）可编辑 + 重新拉取模型

用户指出上游只能新增、不能改，要求像账号池面板那样：点进去编辑、重新拉取模型列表、
逐条管理模型映射。

### 前端（连接与模型页）

- 「已配置的上游」改为带操作的行：**编辑 / 重新拉取 / 删除**。
  「重新拉取」= 打开编辑器并自动拉一次上游模型列表（一次点击完成两件事）。
- 编辑器（内联，移动端友好）：
  - 名称只读（改名请新建后删旧的，避免半改状态）；
  - 协议下拉、base_url、API Key（留空沿用已存的）；
  - **模型映射**：一行一个，可改可移除，**＋ 添加模型**；
  - **发现模型 / 重新拉取**：拉上游 `/models` 渲染复选框，勾选即增删映射行，
    已选模型预勾选；
  - 保存 / 取消。

### 后端（`providers.mbt`）

- 编辑复用 `save_provider`（同名即更新，key 留空沿用 vault）。
- **修了一个联动 bug**：编辑时删掉模型后，`default` 别名仍指向已删除的模型
  （网关启动时引用校验会不通过、对话也会打到不存在的模型）。现在保存时会把
  指向「本上游已不存在模型」的别名候选改指当前第一个模型。

### 验证

- `moon check` 0 errors；`moon test` **333 全绿**（+1）；`moon fmt --check` 干净
- 浏览器实测（临时实例 + 4 模型假上游）：
  行内「重新拉取」→ 编辑器显示「上游共 4 个模型」、现有 2 个预勾选 →
  勾选新增 / 取消勾选删除 / 手动移除行 / 添加空行改名 → 保存 →
  列表变「模型 1 个」；`config.yml` 落盘正确，`default` 别名自动改指
  `gpt-6.2-astra`（截图 page-edit-provider.png）
- 生产部署 active / NRestarts=0；公网 401/200；临时实例 / 假上游 / 隧道已清理

---

## 0.19 2026-12-13 对话页：新对话真的开新会话 + 模型选择器

用户反馈两点：①「新对话」点了没开新对话；②没有模型选择界面。

### ① 「新对话」为何无效

会话按 `(agent, channel, peer, mode)` 去重（`Session::open`）——这是群聊/私聊
连续性的需要，但也意味着同一 peer 永远只有一个会话。前端点击只清了本地 log，
下一条消息后端仍 `open` 回原会话，历史照旧。

修法：
- `agent-engine` 新增 `Session::create_new`（**不按 peer 去重**，每次插入新行，
  id 冲突时追加递增序号，保证同一毫秒连点也唯一）与 `Session::find_by_id`。
- `web-console/chat.mbt` `stream_message` 增加 `session_id~ / new_session~`：
  显式 id 优先 → 否则 new_session 建新会话 → 否则按 peer 复用。
- `/api/chat/stream` 透传 `session_id` / `new_session`；前端「新对话」置
  `forceNew=true`，发送后从 `done` 帧拿新 `session_id`，后续消息带 id 续聊。

### ② 模型选择器

- 新增 `GET /api/models`：把所有上游的模型拍平成 `{provider, model, label}`。
- 对话页头部加模型下拉（与 Agent、会话对端并列）；选项值编码 `provider\u0001model`。
- `llm-gateway` 新增 `chat_stream_provider_cb`（按 provider+model 直连，不走别名）；
  `LoopConfig` 增加 `provider_name/model_name` 与 `with_provider`，`run_stream` /
  `run_once` 在指定时走直连，否则仍走别名路由。

### 验证

- `moon check` 0 errors；`moon test` **335 全绿**（+2）；`moon fmt --check` 干净
- 新增测试：`create_new` 每次不同 id / `open` 仍复用 / `find_by_id` 读回；
  `stream_message` 两次 new_session 得到不同 session、带 session_id 续聊沿用、
  指定 provider+model 直连成功；`/api/models` 返回上游模型
- 浏览器实测（临时实例 + 双模型假上游 m-a/m-b）：
  模型下拉显示 `aoye · m-a` / `aoye · m-b`；选 m-b 发送 → 回「我是 B 模型的回答」；
  点「新对话」→ 日志清空（提示「新对话已开始」）→ 选 m-a 发送 → 只显示新消息与
  「我是 A 模型的回答」，旧对话不再出现（截图 page-dialogue-model.png）
- 生产部署 active / NRestarts=0；公网 401/200；临时实例 / 假上游 / 隧道已清理

### 附带说明

- 排查时发现宿主机 8791 端口被一个非本项目的 `python3 bin/xiaoyan_a2a.py` 手动进程
  占用（回 `{"ok":true,"agent":"xiaoyan"}`），已确认不是 systemd 服务并清理，未影响生产。

---

## 0.20 2026-12-13 把内置工具真正接进对话（「他工具呢」）

用户截图：对话里让它「翻工作区看文件」，它回「这会儿手边没法翻工作区」——
不是模型幻觉，是**根本没给工具**。

### 根因

`web-console/capabilities.mbt` 的 `build_agent_tools` 只注册了 MCP 与 A2A，
`tool-runtime` 里现成的 `register_fs_tools / register_shell_tools / register_http_tools`
从来没人调用：`serve_chat_stream` 也没有构造 `ToolRegistry` / `Sandbox`。
模型拿到的 `tools` 是空表（或只有外部能力），自然只能嘴上说没有。

### 修法

- `capabilities.mbt` 新增 `build_builtin_tools(app, warnings)`：
  - 沙箱根 = `agent_workspace(data_dir)` = `数据目录/workspace`（首次自动建），
    文件管理器里就是 `workspace/` 那个目录。**没有**直接拿数据目录做根：
    `vault.key`、会话库都在数据目录里，而 `read_file` 是 Read 风险（不拦审批），
    配一个 Write 风险的 A2A 工具就能把密钥读出去发走；
  - 注册 `read_file / write_file / list_dir / search`（Read/Write）、`shell`、`http_get`（Dangerous）；
  - `@tool-runtime.Tool` → `@agent-engine.RegisteredTool`（含 `parameters` schema、风险映射）；
  - `build_agent_tools` 先铺内置工具，再叠 MCP / A2A，一个入口给对话用。
- 危险工具的授权：`shell` / 出网在 `normal` 模式下会被审批门拦（原本就有的设计），
  但对话页没有审批 UI，所以给了一个**显式开关**：
  - `agent-engine`：`ApprovalGate` 增加 `trusted` 字段 + `trust_all()` / `is_trusted()`，
    授信后 `decide` 一律 `Allow`（模式信息保留）；默认仍是 `false`，CLI / 定时任务不受影响；
  - `web-console/chat.mbt` `stream_message` 增加 `trust_tools~`，为 `true` 时用授信门；
  - `/api/chat/stream` 透传 `trust_tools`；对话页头部加「允许危险工具」勾选框（默认不勾）。
- 审批门拦截时的工具回包从「只回工具名」改成可读原因：
  `审批门拦截：该操作需要用户确认（shell），本轮未执行`，模型能自己解释给用户。
- 对话页工具提示不再被覆盖：多次调用累积成 `调用工具：a · b · c`。

### 验证

- `moon check` 0 errors；`moon test` **338 全绿**（+3）；`moon fmt --check` 干净
- 新增测试：
  - 审批门 `trust_all()` 连 `deny` 模式都放行、原门仍只读；
  - `build_agent_tools` 里 6 个内置工具都在（`shell` 风险为 Dangerous）；
  - **端到端**：假上游要求调用 `write_file` → 文件真的落到工作区且内容一致；
  - **端到端**：假上游要求 `shell` → 不勾选时文件不存在、勾选 `trust_tools` 后才生成。
- **宿主机真二进制实测**（临时实例 8791 + 假上游 18791 + 三轮对话，走真实 HTTP）：
  - chat1（不授权）→ `tool` 帧 `write_file` → `数据目录/workspace/hello.txt` = `hi from prod-bin`；
  - chat2（不授权）→ `tool` 帧 `shell` → `ran.txt` **不存在**（审批门拦下，模型收到
    `审批门拦截：该操作需要用户确认（shell），本轮未执行`）；
  - chat3（`trust_tools:true`）→ `shell` 执行 → `ran.txt` = `ran`。
- 浏览器实测（390×844 移动端，agent-browser）：对话页头部有「允许危险工具」勾选框（默认不勾）、
  工具行显示 `工具：read_file / write_file / list_dir / search / shell / http_get ·
  工作区 /data/yanxin-v1/toolcheck/data/workspace`；发一条消息后气泡上方累积显示
  `调用工具：write_file`，回答 `文件写好了`（截图 `page-tools-mobile.png`）。
- 生产部署：sha256 `ceb33011…` 原子换 bin → restart，`active` / `NRestarts=0`；
  公网无凭据 401、正确 Basic Auth 200、`/.well-known/agent-card.json` 200；
  登录后页面 meta 为 `agent-workspace = /data/yanxin-v1/workspace`，
  `install -d yanxin-v1:yanxin-v1 /data/yanxin-v1/workspace` 预先建好；
  现网另外 4 个研心服务（qqbot / telegram / weixin / qr-live）未动；
  临时实例、假上游、隧道、临时目录已清理。

### 边界（如实说明）

- 这一轮只接了 `tool-runtime` 的**文件 / shell / HTTP** 三组工具。同包里还有
  `register_terminal_tools`（PTY 会话）、`register_memory_tools`（记忆读写）、
  `register_schedule_tools`（定时任务），**还没**接进对话——它们依赖
  `TerminalManager` / `memory.Db+Bucket+RecallScene` / `Scheduler` 的具体实例，
  需要单独一轮接线与验证。
- 「调用工具：…」提示是流式期间的前端累积，**不入库**；刷新/换会话只看到最终正文。
- 授信只按「这条消息」生效（每次请求带 `trust_tools`），不做全局开关。

---

## 1. 立刻能做的事

```bash
# 0) 克隆（HTTPS + 访问令牌：用户名 cnb，密码 token）
git clone https://cnb.cool/aoye666/yanxin-v1
cd yanxin-v1

export PATH="$HOME/.moon/bin:$PATH"
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"

# 1) 全仓检查（workspace 会同时检查 yanxin + yanzhi）
moon check                        # 预期 0 errors
moon test                         # 预期 yanxin 227 + yanzhi 25 全绿
moon fmt --check

# 2) 构建 CLI
cd yanxin && ./scripts/build-native.sh

# 3) 冒烟
BIN=./_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe
$BIN version --json
$BIN init --data-dir /tmp/t1
$BIN doctor --data-dir /tmp/t1

# 4) 起 Web 控制台（首次会打印初始管理员密码）
$BIN console --data-dir /tmp/t1 --port 8787

# 5) 装研志
cd ../yanzhi && ./build 2>/dev/null || moon build cmd/yanzhi --release --target native

# 6) 把 sidecar 二进制拷进数据目录（否则 `yanxin plugins` 启动 0 个插件）
#    注意：`yanzhi install` 只写 <data-dir>/plugins/<name>/manifest.json，
#    **不会**放 sidecar 二进制。必须手工从构建产物拷到 <data-dir>/plugins/<name>/bin。
#    ⚠️ 本地这版还没有 sidecar 构建产物（五组插件目前仍是库），此步待补。
# mkdir -p ~/.yanxin/plugins/<name>/bin
# cp <sidecar-build-output> ~/.yanxin/plugins/<name>/bin/<entry>
```

预期：`moon check` 0 errors；`moon test` 全绿（yanxin 227 + yanzhi 25）；`yanxin version --json` 输出 `{"version":"0.1.0",...}`。

---

## 2. 项目是什么

**研心（yanxin）= MoonBit native、无 DSH、多进程的开源 Agent 基底。**
**研志（yanzhi）= 跑在研心上的官方 Agent（四模式 + 官方插件）。**

已批准的关键决策（不要重新讨论）：

| 主题 | 决策 |
|---|---|
| 运行时 | 纯 MoonBit native，彻底脱离 DSH/Cordis |
| 进程拓扑 | core / gateway / console / plugin-sidecar，JSON-RPC 互联，core 是唯一状态所有者 |
| 插件 | 第一版 native sidecar 热插拔；Wasm 第二步；不做 `.so` 内加载 |
| 记忆 | 核心内置（SQLite FTS + 向量），可插拔后端；ReMe 只是可选 provider |
| 知识分层 | Agent 级统一记忆 + 群级独立记忆空间 |
| 个性化 | `AGENTS.md` / `SOUL.md` / `USER.md` + `boot.md`（初始化后自毁） |
| 模式 | 模式 = 人格基底 + 提示 + 工具权限 + 记忆可见性 + 触发策略的组合，不是独立 Agent |
| 渠道 | 官方支持 Milky / QQ 官方 / OneBot 11 兼容；Satori/Telegram 实验 |
| AI 网关 | 独立子命令 `yanxin gateway`，OpenAI 兼容，只做路由+治理+观测，**不做计费** |
| 开源协议 | Apache-2.0 |
| 首发平台 | Linux + Docker；Windows 第二里程碑；移动端未来 |

完整能力地图：`CAPABILITY-MAP.md`（12 个模块、构建顺序）。

---

## 3. 仓库与目录结构

**仓库**：<https://cnb.cool/aoye666/yanxin-v1>（CNB **私有仓**；认证：用户名填 `cnb`，密码填访问令牌，令牌需有该仓库读权限）

```bash
git clone https://cnb.cool/aoye666/yanxin-v1 yanxin-v1
```

**这是 monorepo**：`moon.work` 声明了两个 MoonBit 模块，workspace 依赖可直接解析。

```text
yanxin-v1/
├── moon.work                   ← workspace：./yanxin + ./yanzhi
├── .gitattributes              ← 统一 LF 行尾（防 VERSION/*.sh 被写成 CRLF）
├── README.md                   ← 项目总览
├── HANDOFF.md                  ← 本文（先读）
├── CAPABILITY-MAP.md           ← 12 模块能力地图（已批准）
├── SPEC-<module>.md            ← 12 份模块规格
├── docs/DECISION-PACK.md       ← 成本/风险/方案对比
├── yanxin/                     ← 基底（git 历史保留）
│   ├── moon.mod                ← 依赖 async@0.22.5、moonyaml@0.2.1、本地 aoye/yanxin
│   ├── foundation/             ← 9 个包 + 5 个 C stub（SQLite/SHA256/OpenSSL/UDS/PTY）
│   ├── llm-gateway/ agent-engine/ memory/ plugin-system/
│   ├── scheduler/ tool-runtime/ channel-gateway/ web-console/
│   ├── ops-distribution/       ← 发行相关，详见下方展开
│   │   ├── scripts/
│   │   │   ├── build-release.sh     ← 构建 tar.gz + SHA256SUMS + manifest
│   │   │   ├── verify-release.sh    ← 解包 → version → init → doctor
│   │   │   └── smoke.sh             ← 冒烟
│   │   ├── installer/
│   │   │   ├── install.sh           ← 解压到 PREFIX/<version>，切 current，装 systemd
│   │   │   ├── upgrade.sh           ← 备份 → 停服 → 换版本 → 启动 → doctor，失败回滚
│   │   │   └── uninstall.sh
│   │   ├── systemd/yanxin.service
│   │   ├── docker/{Dockerfile,docker-compose.yml,entrypoint.sh}
│   │   ├── ci/{build.yml,release.yml}
│   │   ├── docs/{install.md,upgrade.md,rollback.md}
│   │   └── README.md
│   ├── cmd/yanxin/             ← CLI：init/doctor/serve/gateway/backup/restore/console/migrate/version
│   ├── docs/                   ← HANDOFF-<module>.md（每模块的坑与偏差）
│   ├── tasks/                  ← plan-*.md + todo-*.md（账本）
│   └── scripts/                ← build-native / test-native / bench-foundation / soak-foundation / check-disk
└── yanzhi/                     ← 官方 Agent（git 历史保留）
    ├── world/ companion/ group/ media/ preset/   ← 五组插件（纯逻辑层）
    ├── agent/                  ← 包清单 / 组装 / boot.md / verify
    ├── cmd/yanzhi/             ← install / verify / version
    └── docs/HANDOFF-yanzhi-agent.md
```

**可参考的旧代码**：`/data/dsh/home/yanxin/repo/moon/`（旧研心 TS 仓库里的 MoonBit 包）
- 9 个包共 6,850 行零 js 依赖（qqbot / setup / memory / audit / schedule / window / admin / console / media / world 纯逻辑）
- `world` 的 `bind.mbt`+`host.mbt`+`loop.mbt` 共 740 行依赖 `@js_async`，需换 native 实现

## 4. 环境与构建（踩坑清单，必读）

### 4.1 工具链

```bash
export PATH="$HOME/.moon/bin:$PATH"        # moon 不在默认 PATH
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"  # native 编译需要 C 编译器
```

`cc-wrapper.sh` 转发给 `zig cc`。**注意：`./scripts/build-native.sh` 和 `test-native.sh` 已自动设置这两个变量**，直接跑脚本即可；只有单独跑 `moon` 命令时才需要手动设。

### 4.2 已知环境坑

| 坑 | 现象 | 处理 |
|---|---|---|
| 磁盘写满 | `ENOSPC` / `No space left on device` / `cc: fatal error: IO failure on output stream` | 工作区在 `/data/dsh`（20G，**不是** `/`）；`df -h /data/dsh` 看，`_build`（400M+）和 `~/.cache/zig/o`（能涨到 6.4G）是大头 |
| zig 缓存被清 | 链接报 `crt1.o` / `libc.so.6` 找不到 | `rm -rf ~/.cache/zig` 后**先跑一次** `zig cc -o /tmp/x.bin /tmp/x.c`（缓存重建）再 `moon build`，否则链接仍指向已删的缓存路径 |
| `/tmp` 测试残留 | 全量测试偶发 `@storage.migrate` 失败 / 看起来随机挂 | `/tmp` 是 256M tmpfs，`moon test` 会留下 `yanxin-*` 临时库不自动清；跑测试前后 `./yanxin/ops-distribution/scripts/clean-test-tmp.sh`（只删 `/tmp/yanxin-*`） |
| `async@0.22.10` 不兼容 | `moonc v0.10.20` 报 `timer_id not found` | 钉死 `async@0.22.5`（`moon.mod` 已钉） |
| `moonbit-community/yaml` 不兼容 | `StringBuilder(capacity=)` 报错 | 已换 `moonbitstack/moonyaml@0.2.1` |

### 4.3 MoonBit 语法/API 坑（会反复踩）

| 写法 | 正确写法 |
|---|---|
| `s.to_ascii_uppercase()` | `s.to_upper()` |
| `StringBuilder::new()` | `StringBuilder()` |
| `s.get_view(end=n).to_owned()` | `s[:n].to_owned()`（`get_view` 返回 `StringView?`） |
| `pub fn f(x : Int = 1)` | `pub fn f(x~ : Int = 1)` — **默认值必须带标签** |
| `enum E { A }` 当错误 | `suberror E { A }` — 只有 suberror 能 `raise` |
| `@llm_gateway.f()` | `@llm-gateway.f()` — 包名含连字符时保留连字符 |
| `catch { e => raise e }` | 子错误类型与 `Error` 不匹配会编译失败；用 `priv enum` 包装返回 |
| `write_file(append=true)` | 必须同时给 `create_mode=@fs.CreateMode::OpenOrCreate`，否则覆盖 |
| `Json` 有 `Boolean` 构造器 | 实际是 `True` / `False` |
| `@json.parse` 在多行字符串 | 用 `let x = #| ...` 赋值再传，不要直接放进调用 |
| 字段名 `module` / `method` / `alias` / `override` | 都是保留字，改名（`module_name` / `method_name` / `alias_name` / `override_value`） |
| 子包 import 同仓主包 | 子包必须有独立 `moon.pkg` 并显式 `import "aoye/yanxin/llm-gateway"`，否则类型全丢 — **建议尽量不拆子包** |
| 测试引用同包符号 | 用 `@pkg.name` 全限定，否则 `test_unqualified_package` 警告 |

---

## 5. 未解决问题（优先级最高）

### 5.1 曾经的阻塞 bug —— 已全部修复

| # | 问题 | 状态 |
|---|---|---|
| B1 | `@http` 同进程 server/client 的 accept 不返回 | ✅ 已修（提交 `824d286`），`openai_test.mbt` / web-console `server_test.mbt` 均有真实 HTTP 往返 |
| B2 | SIGTERM 不优雅退出 | ✅ 已修（提交 `5d11394`），`serve_stop` / `gateway_stop` 正常打印 |

### 5.2 llm-gateway 仍存在的 3 项

1. 并发限流（`max_concurrency` 令牌桶）未实现
2. vault 密钥读取未接线（当前只读 `YANXIN_KEY_<REF>` 环境变量）
3. `provider.models` 严格校验未做（别名候选可指向未声明模型）

详见 `yanxin/docs/HANDOFF-llm-gateway.md`。

### 5.3 web-console 仍缺的 2 项

1. 对话发送 / 任务创建未接 `agent-engine`（只有只读列表与 SSE 骨架）
2. 真实浏览器交互只做过登录 + 总览 + 系统 / 定时页，其余页面待补

### 5.4 foundation 的 6 项偏差

详见 `yanxin/docs/HANDOFF-foundation.md`，最关键是：IPC 用 TCP 回环而非 Unix socket。

---

## 6. 已完成模块状态

| 模块 | 位置 | 规模 / 证据 |
| --- | --- | --- |
| `foundation` | `yanxin/foundation/` | 9 包 + 3 个 C stub（SQLite / SHA-256 / OpenSSL / UDS / PTY） |
| `llm-gateway` | `yanxin/llm-gateway/` | 配置 / 路由 / 错误分类 / SSE / usage / embeddings / 重试 / HTTP 层，31 测试 |
| `agent-engine` | `yanxin/agent-engine/` | 15 任务，Agent / 会话 / 任务 / 上下文 / 压缩 / 审批 / 模式 |
| `memory` | `yanxin/memory/` | 14 任务，桶 / FTS5 / 向量 / 召回 / 去重 / 衰减 / ReMe 导入 |
| `plugin-system` | `yanxin/plugin-system/` | 12 任务，manifest / sidecar / RPC / 权限 / 退避 / blue-green |
| `scheduler` | `yanxin/scheduler/` | 12 任务，cron / interval / once / 窗口 / 持久化 |
| `tool-runtime` | `yanxin/tool-runtime/` | 14 任务，工具模型 / 沙箱 / 内置工具 / 执行入口 / MCP / 插件工具 |
| `channel-gateway` | `yanxin/channel-gateway/` | 13 任务，统一消息模型 / 三协议 / 账号 / 身份 / 路由 / 重连 |
| `web-console` | `yanxin/web-console/` | 认证 / 登录页 / 外壳 / 工作台 API / SSE / WS 终端 / 文件 / 记忆 / 定时 |
| `ops-distribution` | `yanxin/ops-distribution/` | installer / systemd / docker / build-release / verify / CI |
| `yanzhi-plugins` | `yanzhi/{world,companion,group,media,preset}/` | 世界 / 陪伴 / 群聊 / 媒体 / 预设，13 测试（5+3+3+1+1） |
| `yanzhi-agent` | `yanzhi/agent/` + `yanzhi/cmd/yanzhi/` | 包清单 / 组装 / boot.md / verify / CLI，12 测试 |

> **测试数口径**：`yanzhi` 合计 **25** 是整个 `yanzhi/` 模块的实测值，拆分是
> world 5 / companion 3 / group 3 / media 1 / preset 1（五组插件共 **13**）+ agent 12。
> 不要把 25 重复计到五组插件头上。`yanxin` 合计 **227**，全仓 **252**（2026-12-04 在 HEAD `8371ccc` 实测）。

---

## 7. 下一步（建议顺序）

### 阶段 1：可行性验证 —— ✅ 全部完成（2026-11-27）

| 轮次 | 内容 | 结果 |
|---|---|---|
| 1–2 | **UDS stub** | ✅ `foundation/ipc/uds.c` + `uds.mbt`；`IpcServer` 已切 socket 路径 |
| 3–4 | **PTY stub** | ✅ `foundation/process/pty.c` + `pty.mbt`；宿主机可用，容器沙箱 `EACCES` 属环境限制 |
| 5 | 修 B2（SIGTERM） | ✅ 根因是「取消是协作式的、`catch` 捕不到」，清理改 `defer` |
| 6 | 修 B1（`@http` 同进程） | ✅ 定位为 `run_forever` 与外层 task group 嵌套；改手动 accept |

### 阶段 2：按模块推进 —— ✅ 12 个模块全部落地（2026-11-27 ~ 11-30）

| 模块 | 状态 | 提交 |
| --- | --- | --- |
| `agent-engine` | ✅ 15 任务 | `93eef63` |
| `memory` | ✅ 14 任务 | `691bac1` |
| `plugin-system` | ✅ 12 任务 | `5eb797a` |
| `scheduler` | ✅ 12 任务 | `4dfc445` |
| `tool-runtime` | ✅ 14 任务 | `b6e8ba0` |
| `channel-gateway` | ✅ 13 任务 | `b9c5ac5` |
| `web-console` | ✅ 认证/外壳/API/SSE/WS | `29d08ae` |
| `ops-distribution` | ✅ 14 任务 | `66b16d7` |
| `llm-gateway` 补齐 | ✅ embeddings/重试/密钥 | `5ed932b` |
| `yanzhi-plugins` | ✅ 18 任务（纯逻辑层） | yanzhi `e78c95f` |
| `yanzhi-agent` | ✅ 13 任务 | yanzhi `3789829` |

### 阶段 3：收尾（进行中）

1. web-console 对话发送 / 任务创建接 `agent-engine`
2. yanzhi 五组插件编译为 sidecar + `plugin-system` 启动编排
3. llm-gateway 并发限流 / vault 接线 / provider.models 严格校验
4. 真实渠道联调（Milky）
5. 人类 review

---

## 8. 工作约定

### 代码

- 包内按职责拆小文件，不用巨型 `util`/`misc`
- 公开 API 收窄；`suberror` 表达可恢复错误，核心路径禁止 `panic`
- 跨进程只用 JSON；进程内用强类型
- 外部输入在边界校验，内部不重复防御
- 日志走 `foundation/log`，不直接 `println`

### 测试

- 表驱动优先
- 每个模块至少覆盖：正常路径、错误路径、边界
- 不访问外网（用假 server）
- 不依赖真实 QQ / LLM

### 提交

- 每个模块完工提交一次，message 写清模块与验证结果
- 交接文档必写「已验收 / 未验收 / 已知偏差」

### 与用户协作

- **spec 和 plan 都要等批准**，不要自己往下推（2026-11-30 起用户已授权：后续模块不再逐项等批准，可自主推进到底）
- 偏差要主动登记，不要隐瞒
- 无法完成的事直接说，不要用「大概是 XXX 问题」搪塞
- 服务器重启后先自检（磁盘 / git / check / test）再继续

---

## 9. 关键文件索引

| 要做什么 | 看哪个文件 |
|---|---|
| 了解整体架构 | `CAPABILITY-MAP.md` |
| 判断要不要继续 | `docs/DECISION-PACK.md` |
| 看某模块怎么设计 | `SPEC-<module>.md`（12 个都在根目录） |
| 知道某模块有啥坑 | `yanxin/docs/HANDOFF-<module>.md` |
| 查 IPC 协议 | `yanxin/docs/IPC.md` |
| 查 CLI 用法 | `yanxin/docs/foundation.md` |
| 看任务进度 | `yanxin/tasks/todo*.md` |
| 装发行包 | `yanxin/ops-distribution/docs/install.md` |
| 研志插件实现 | `yanzhi/{world,companion,group,media,preset}/` |
| 研志安装器 | `yanzhi/agent/` + `yanzhi/cmd/yanzhi/` |
| 搬旧研心代码 | `/data/dsh/home/yanxin/repo/moon/` |

---

## 10. 环境变量与凭据

**代码里不存真实密钥**。当前约定：

| 场景 | 方式 |
| --- | --- |
| provider API Key | 环境变量 `YANXIN_KEY_<KEY_REF大写>`，单 provider 可用 `YANXIN_KEY` |
| 渠道凭据 | `config.yml` 只写 `key_ref`，真实值放 vault / 环境变量 |
| 控制台管理员 | `yanxin console` 首次启动生成并打印一次，哈希存 DB |

`parse_gateway_config` 会检测看起来像密钥的值并拒绝写入 `config.yml`。

### 常用命令

```bash
# 起控制台（首次会打印初始管理员密码）
yanxin console --data-dir ~/.yanxin --port 8787

# 装研志到研心数据目录
yanzhi install --data-dir ~/.yanxin
yanzhi verify --data-dir ~/.yanxin

# 构建发行包
./ops-distribution/scripts/build-release.sh
./ops-distribution/scripts/verify-release.sh dist/yanxin-linux-x64.tar.gz

# 跑全量测试前后清 /tmp 残留（256M tmpfs，不清会「随机挂」）
./ops-distribution/scripts/clean-test-tmp.sh
moon test
./ops-distribution/scripts/clean-test-tmp.sh
```
