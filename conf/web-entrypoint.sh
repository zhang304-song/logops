#!/bin/sh
set -eu

# 检查端口环境变量
: "${WEB_INTERNAL_PORT:?未设置容器内部端口}"

# 将配置模板中的端口变量替换为实际值
# envsubst 需要接收字面量变量名，由它执行替换。
# shellcheck disable=SC2016
envsubst '${WEB_INTERNAL_PORT}' \
    < /etc/logops/conf/nginx.conf \
    > /tmp/logops-nginx.conf

# 检查 Nginx 配置是否合法
nginx -t -c /tmp/logops-nginx.conf

# 启动 Nginx 服务
exec "$@"
