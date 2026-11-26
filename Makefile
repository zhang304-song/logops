SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.RECIPEPREFIX := >
.DEFAULT_GOAL := help

.PHONY: help build up check report deploy cron backup

help:
> @echo "========== LogOps 项目管理 =========="
> @echo "make build   构建 Web 镜像"
> @echo "make up      启动容器并等待健康检查"
> @echo "make check   执行系统巡检"
> @echo "make report  执行每日日志分析"
> @echo "make deploy  一键部署"
> @echo "make cron    安装定时任务"
> @echo "make backup  数据库全量备份"

build:
> ./init.sh
> set -a; source ./.env; set +a; \
    docker build --pull=false \
        --build-arg WEB_INTERNAL_PORT="$$WEB_INTERNAL_PORT" \
        -t "$${LOGOPS_WEB_IMAGE:-logops-web:multi-r2}" .

up:
> set -a; source ./.env; set +a; \
    docker compose up -d \
        --no-build \
        --pull never \
        --wait \
        --wait-timeout "$$HEALTH_TIMEOUT"

check:
> ./check.sh

report:
> ./daily_report.sh

deploy:
> ./deploy.sh

cron:
> ./install_cron.sh

backup:
> ./backup_db.sh
