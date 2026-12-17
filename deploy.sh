#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"

export LC_ALL=C
export TZ=Asia/Shanghai

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

die() {
    log "ERROR: $*" >&2
    exit 1
}

usage() {
    echo "用法: $0 [--simulate-failure]"
    echo "功能: 一键部署日志分析服务"
    echo "--simulate-failure 用于测试部署回滚"
}

simulate_failure=0

case "${1:-}" in
    "")
        [[ $# -eq 0 ]] || { usage >&2; exit 2; }
        ;;
    --help|-h)
        usage
        exit 0
        ;;
    --simulate-failure)
        [[ $# -eq 1 ]] || { usage >&2; exit 2; }
        simulate_failure=1
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

# 1. 初始化项目
log "========== LogOps 一键部署开始 =========="

./init.sh

set -a
source ./.env
set +a

[[ ${HEALTH_TIMEOUT:-} =~ ^[1-9][0-9]{0,5}$ ]] \
    || die "健康检查超时时间配置不合法"

docker compose config -q

command -v flock >/dev/null || die "缺少 flock"

exec 8>out/.deploy.lock
flock -n 8 || die "已有部署任务正在执行"

./generate_logs.sh

# 2. 记录部署前的状态
image="${LOGOPS_WEB_IMAGE:-logops-web:multi-r2}"
version="$(date +%Y%m%d%H%M%S)-$$"

candidate="logops-web:candidate-$version"
backup="logops-web:rollback-$version"

old_image=""
existing=0
changed=0
phase="部署前检查"

web_id=$(docker compose ps -a -q web)
db_id=$(docker compose ps -a -q db)

old_image=$(docker image inspect \
    --format '{{.Id}}' "$image" 2>/dev/null || true)

if [[ -n $web_id || -n $db_id ]]; then
    [[ -n $web_id && -n $db_id ]] \
        || die "现有容器状态不完整，请先检查"

    for cid in "$web_id" "$db_id"; do
        state=$(docker inspect --format \
            '{{.State.Status}} {{.State.Health.Status}}' "$cid")

        [[ $state == "running healthy" ]] \
            || die "现有容器不健康，请先恢复服务"
    done

    existing=1

    running_image=$(docker inspect \
        --format '{{.Image}}' "$web_id")

    [[ $running_image == "$old_image" ]] \
        || die "运行镜像与正式镜像标签不一致"
fi

if [[ -n $old_image ]]; then
    docker tag "$old_image" "$backup"
    log "原镜像已保留: $backup"
fi

# 3. 定义回滚机制
rollback() {
    log "开始执行部署回滚"

    if (( existing == 1 )); then
        docker tag "$backup" "$image" || return 1

        docker compose up -d \
            --no-build \
            --pull never \
            --wait \
            --wait-timeout "$HEALTH_TIMEOUT" \
            || return 1

        log "原有服务版本已恢复"
    else
        # 首次部署失败时清理新建容器，不删除数据卷
        docker compose down || return 1

        if [[ -n $old_image ]]; then
            docker tag "$backup" "$image" || return 1
        elif docker image inspect "$image" >/dev/null 2>&1; then
            docker image rm "$image" || return 1
        fi

        log "首次部署产生的容器已清理"
    fi

    log "PASS: 部署回滚成功"
}

cleanup() {
    rc=$?
    trap - EXIT
    set +e

    if (( rc != 0 )); then
        log "ERROR: $phase 失败，退出码 $rc" >&2

        if (( changed == 1 )); then
            if ! rollback; then
                log "ERROR: 回滚失败，请人工检查" >&2
                exit 1
            fi
        else
            log "原有运行服务未被替换"
        fi
    fi

    if docker image inspect "$candidate" >/dev/null 2>&1; then
        docker image rm "$candidate" >/dev/null 2>&1 \
            || log "WARN: 临时镜像标签未清理"
    fi

    exit "$rc"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 4. 构建候选镜像
phase="镜像构建"
build_options=()
if [[ ${LOGOPS_BUILD_NO_CACHE:-0} == 1 ]]; then
    build_options+=(--no-cache)
fi
if (( simulate_failure == 1 )); then
    build_options+=(--label "logops.rollback-test=$version")
fi

docker image inspect nginx:1.31.8 \
    postgres:16-alpine >/dev/null

log "开始构建候选镜像"

docker build "${build_options[@]}" \
    --pull=false \
    --build-arg WEB_INTERNAL_PORT="$WEB_INTERNAL_PORT" \
    -t "$candidate" .

log "候选镜像构建成功"

# 5. 启动服务并等待健康检查
phase="容器部署"
changed=1

docker tag "$candidate" "$image"

docker compose up -d \
    --no-build \
    --pull never \
    --wait \
    --wait-timeout "$HEALTH_TIMEOUT"

log "Web 与 DB 容器健康检查通过"
running_candidate=$(docker inspect --format '{{.Image}}' "$(docker compose ps -q web)")
log "当前运行镜像ID: $running_candidate"

# 6. 可控故障注入，用于回滚实验
if (( simulate_failure == 1 )); then
    phase="模拟部署故障"
    die "主动触发测试故障"
fi

# 7. 自动分析及入库
phase="日志分析及入库"

./daily_report.sh

# 8. 区分服务器自检与浏览器访问，公网地址由课堂环境提供。
log "PASS: LogOps 一键部署成功"
case "$WEB_BIND" in
    0.0.0.0)
        log "教室浏览器: http://<服务器IP或域名>:${WEB_PORT}/ （请替换尖括号及其中内容）"
        log "服务器本机自检: curl -fsS http://127.0.0.1:${WEB_PORT}/health"
        ;;
    127.0.0.1)
        log "仅限服务器本机访问: http://127.0.0.1:${WEB_PORT}/"
        log "课堂直连请先确认访问范围，再将 .env 中 WEB_BIND 改为 0.0.0.0 并重新部署"
        ;;
    *)
        log "Web 访问地址: http://${WEB_BIND}:${WEB_PORT}/"
        ;;
esac
log "========== LogOps 一键部署结束 =========="
