# 第一阶段：构建环境（Builder）

FROM ubuntu:22.04 AS builder

# 设置构建工作目录
WORKDIR /src

# 复制网页、配置文件和启动脚本
COPY web/index.html conf/nginx.conf conf/web-entrypoint.sh ./

# 创建构建产物目录并统一文件换行格式
RUN mkdir -p /build \
    && sed 's/\r$//' index.html > /build/index.html \
    && sed 's/\r$//' nginx.conf > /build/nginx.conf \
    && sed 's/\r$//' web-entrypoint.sh > /build/web-entrypoint.sh

# 检查文件完整性和脚本语法
RUN test -s /build/index.html \
    && test -s /build/nginx.conf \
    && grep -Fq '<!DOCTYPE html>' /build/index.html \
    && sh -n /build/web-entrypoint.sh \
    && chmod 755 /build/web-entrypoint.sh


# 第二阶段：运行环境（Runtime）

FROM nginx:alpine AS runtime

# 接收构建参数
ARG WEB_INTERNAL_PORT

# 设置容器环境变量
ENV WEB_INTERNAL_PORT=${WEB_INTERNAL_PORT}

# 从构建阶段复制网页文件
COPY --from=builder /build/index.html /usr/share/nginx/html/index.html

# 从构建阶段复制 Nginx 配置模板
COPY --from=builder /build/nginx.conf /etc/logops/conf/nginx.conf

# 从构建阶段复制容器启动脚本
COPY --from=builder /build/web-entrypoint.sh /usr/local/bin/logops-web-entrypoint

# 创建报告挂载目录并设置权限
RUN mkdir -p /var/lib/logops/report \
    && chmod 755 /usr/local/bin/logops-web-entrypoint

# 使用非 root 用户运行容器
USER nginx

# 声明容器服务端口
EXPOSE ${WEB_INTERNAL_PORT}

# 容器健康检查
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

# 执行容器初始化脚本
ENTRYPOINT ["/usr/local/bin/logops-web-entrypoint"]

# 启动 Nginx 前台服务
CMD ["nginx", "-c", "/tmp/logops-nginx.conf", "-g", "daemon off;"]
