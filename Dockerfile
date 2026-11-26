# 第一阶段：基于常规 Nginx 提取运行组件
FROM nginx:1.31.8 AS builder

WORKDIR /src

# 复制项目文件及运行环境提取脚本
COPY web/index.html ./
COPY conf/nginx.conf ./
COPY conf/web-entrypoint.sh ./
COPY build/assemble-runtime.sh ./

# 组装最小化运行文件系统
RUN /bin/sh /src/assemble-runtime.sh


# 第二阶段：最小化运行环境
FROM scratch AS runtime

LABEL description="LogOps minimal multi-stage image"

# 仅复制必要运行组件
COPY --from=builder /rootfs/ /

# 接收端口参数
ARG WEB_INTERNAL_PORT
ENV WEB_INTERNAL_PORT=${WEB_INTERNAL_PORT}

# 设置程序搜索路径
ENV PATH=/usr/local/bin:/usr/sbin:/usr/bin:/bin

# 非 root 用户运行
USER 101:101

# 声明服务端口
EXPOSE ${WEB_INTERNAL_PORT}

# 健康检查
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD curl -fsS --max-time 2 -o /dev/null \
    "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

# 保持 Nginx 优雅停止机制
STOPSIGNAL SIGQUIT

# 容器启动入口
ENTRYPOINT ["/usr/local/bin/logops-web-entrypoint"]

# 前台运行 Nginx
CMD ["/usr/sbin/nginx", "-c", "/tmp/logops-nginx.conf", "-g", "daemon off;"]