# syntax=docker/dockerfile:1
#
# 研心 Docker 镜像：多阶段构建。
#   builder：Debian + MoonBit 工具链，从源码构建 native 可执行文件；
#   runtime：debian:bookworm-slim（PTY / OpenSSL 的 dlopen 需要 libssl3）。
#
# 构建上下文是本模块根目录（yanxin/），不是 docker/ 目录：
#   docker build -f ops-distribution/docker/Dockerfile -t yanxin .
# compose 里对应 context: ../..

FROM debian:bookworm-slim AS builder

ENV HOME=/root
ENV PATH=/root/.moon/bin:$PATH
# 工具链版本可覆盖（CI 需要复现时传 --build-arg MOONBIT_VERSION=...）。
ARG MOONBIT_VERSION=latest

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      ca-certificates curl git build-essential \
    && rm -rf /var/lib/apt/lists/*

# 用官方安装脚本装 MoonBit；先落盘再执行，不把远程内容直接管道给 shell。
RUN curl -fsSL https://cli.moonbitlang.com/install/unix.sh -o /tmp/moonbit-install.sh \
    && bash /tmp/moonbit-install.sh "$MOONBIT_VERSION" \
    && rm -f /tmp/moonbit-install.sh \
    && moon version

WORKDIR /src
COPY . .

# 与 scripts/build-native.sh 等价的构建入口（native + release）。
RUN ./scripts/build-native.sh

# 把产物、版本与 git sha 收进 /out：运行时 `yanxin version` 从 VERSION / GIT_SHA 读。
ARG GIT_SHA=""
RUN set -e; \
    BIN="$(find _build/native/release/build -type f \
      -path '*/aoye/yanxin/cmd/yanxin/yanxin.exe' | head -n 1)"; \
    if [ -z "$BIN" ]; then \
      echo "错误：找不到 native 产物 aoye/yanxin/cmd/yanxin/yanxin.exe" >&2; \
      exit 1; \
    fi; \
    mkdir -p /out; \
    cp "$BIN" /out/yanxin; \
    chmod +x /out/yanxin; \
    VERSION="$(tr -d '[:space:]' < VERSION)"; \
    SHA="${GIT_SHA:-$(git rev-parse HEAD 2>/dev/null || true)}"; \
    if [ -z "$SHA" ]; then SHA="unknown"; fi; \
    printf '%s\n' "$VERSION" > /out/VERSION; \
    printf '%s\n' "$SHA" > /out/GIT_SHA

FROM debian:bookworm-slim AS runtime

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libssl3 tini \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /var/lib/yanxin /etc/yanxin /opt/yanxin \
    && useradd --system --home /var/lib/yanxin --shell /usr/sbin/nologin yanxin \
    && chown -R yanxin:yanxin /var/lib/yanxin /etc/yanxin /opt/yanxin

COPY --from=builder /out/yanxin /usr/local/bin/yanxin
COPY ops-distribution/docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

# VERSION / GIT_SHA 放 /opt/yanxin；WORKDIR 也在这里，`yanxin version` 从 cwd 往上找得到。
COPY --from=builder /out/VERSION /out/GIT_SHA /opt/yanxin/
WORKDIR /opt/yanxin

USER yanxin
VOLUME ["/var/lib/yanxin"]
EXPOSE 8787
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["serve", "--data-dir", "/var/lib/yanxin"]
