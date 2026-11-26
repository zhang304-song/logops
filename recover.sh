#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"

export LC_ALL=C
export TZ=Asia/Shanghai

usage() {
    echo "用法: $0 [--help]"
    echo "自动巡检并尝试恢复停止或不健康的容器"
}

if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && $1 == "--help" ]]; then
        usage
        exit 0
    fi
    usage >&2
    exit 2
fi

trap 'echo "ERROR: 恢复脚本第 $LINENO 行执行失败" >&2; exit 1' ERR

mkdir -p out

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*" \
        | tee -a out/recovery.log
}

[[ -r .env ]] || {
    log "ERROR: 缺少 .env"
    exit 1
}

source ./.env

[[ ${HEALTH_TIMEOUT:-} =~ ^[1-9][0-9]{0,5}$ ]] || {
    log "ERROR: 健康检查超时时间配置不合法"
    exit 1
}

# 避免与部署、每日分析任务同时操作容器
exec 8>out/.deploy.lock
if ! flock -n 8; then
    log "SKIP: 正在部署，暂不执行恢复"
    exit 0
fi

exec 9>out/.daily.lock
if ! flock -n 9; then
    log "SKIP: 正在分析日报，暂不执行恢复"
    exit 0
fi

# 首先执行完整巡检
if ./check.sh; then
    echo "PASS: 系统正常，无需故障恢复"
    exit 0
fi

log "检测到异常，开始判断故障类型"

state_of() {
    docker inspect --format \
        '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
        "$1"
}

# 等待容器恢复健康
wait_healthy() {
    local cid=$1
    local deadline=$((SECONDS + HEALTH_TIMEOUT))
    local state

    while (( SECONDS < deadline )); do
        if state=$(state_of "$cid" 2>/dev/null) &&
           [[ $state == "running healthy" ]]; then
            return 0
        fi
        sleep 2
    done

    return 1
}

attempted=0
rc=0

# 优先检查数据库，再检查 Web
for service in db web; do
    if ! cid=$(docker compose ps -a -q "$service"); then
        log "ERROR: 无法查询 $service 容器"
        rc=1
        continue
    fi

    if [[ -z $cid ]]; then
        log "WARN: $service 容器不存在，需要人工检查"
        rc=1
        continue
    fi

    if ! state=$(state_of "$cid"); then
        log "ERROR: 无法获取 $service 容器状态"
        rc=1
        continue
    fi

    case "$state" in
        "running healthy")
            log "OK: $service 正常，无需恢复"
            continue
            ;;
        exited\ *|created\ *)
            attempted=1
            log "RECOVER: 尝试启动 $service 容器"

            if ! docker compose start "$service"; then
                log "ERROR: $service 启动失败"
                rc=1
                continue
            fi
            ;;
        "running unhealthy")
            attempted=1
            log "RECOVER: 尝试重启 $service 容器"

            if ! docker compose restart --no-deps "$service"; then
                log "ERROR: $service 重启失败"
                rc=1
                continue
            fi
            ;;
        *)
            log "WARN: $service 当前状态为 $state，暂不干预"
            rc=1
            continue
            ;;
    esac

    if wait_healthy "$cid"; then
        log "PASS: $service 容器已恢复健康"
    else
        log "ERROR: $service 容器恢复超时"
        rc=1
    fi
done

if (( attempted == 0 )); then
    log "WARN: 无可自动恢复的容器故障，请检查告警日志"
    exit 1
fi

log "执行恢复后的完整巡检"

if ./check.sh && (( rc == 0 )); then
    log "PASS: 自动故障恢复成功"
    exit 0
else
    log "FAIL: 系统仍存在异常，需要人工检查"
    exit 1
fi
