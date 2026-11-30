# 研心 Docker 镜像（运行阶段）。
# 构建前置：CI / build-release.sh 先把 native 二进制放到 build/yanxin。
FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libssl3 tini \
    && rm -rf /var/lib/apt/lists/*

COPY build/yanxin /usr/local/bin/yanxin
RUN mkdir -p /var/lib/yanxin /etc/yanxin \
    && useradd --system --home /var/lib/yanxin --shell /usr/sbin/nologin yanxin \
    && chown -R yanxin:yanxin /var/lib/yanxin /etc/yanxin

USER yanxin
VOLUME ["/var/lib/yanxin"]
EXPOSE 8787
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/yanxin"]
CMD ["serve", "--data-dir", "/var/lib/yanxin"]
