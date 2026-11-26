#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"
export LC_ALL=C

usage() {
    echo "用法: $0 [--disk-threshold N] [--mem-threshold N]"
    echo "检查磁盘、内存、容器状态、端口及Web服务"
    echo "默认阈值从 .env 读取"
}

valid_threshold() {
    [[ $1 =~ ^(0|[1-9][0-9]?|100)$ ]]
}

disk_override=""
mem_override=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --help)
            usage
            exit 0
            ;;
        --disk-threshold|--mem-threshold)
            if [[ $# -lt 2 ]] || ! valid_threshold "$2"; then
                usage >&2
                exit 2
            fi
            if [[ $1 == "--disk-threshold" ]]; then
                disk_override=$2
            else
                mem_override=$2
            fi
            shift 2
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
done

mkdir -p out
ALERT_LOG="out/alert.log"
rc=0

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

alert() {
    log "ALERT: $*" | tee -a "$ALERT_LOG" >&2
    rc=1
}

trap 'echo "ERROR: 巡检脚本执行失败，第 $LINENO 行" >&2; exit 1' ERR

if [[ ! -r .env ]]; then
    alert "缺少 .env，请先执行 init.sh"
    exit 1
fi

source ./.env

DISK_LIMIT="${disk_override:-${DISK_THRESHOLD:-}}"
MEM_LIMIT="${mem_override:-${MEM_THRESHOLD:-}}"

if ! valid_threshold "$DISK_LIMIT" ||
   ! valid_threshold "$MEM_LIMIT"; then
    alert "巡检阈值配置不合法"
    exit 1
fi

if [[ ! ${WEB_PORT:-} =~ ^[1-9][0-9]{0,4}$ ]] ||
   (( WEB_PORT > 65535 )) ||
   [[ -z ${WEB_BIND:-} ]]; then
    alert "Web端口或监听地址配置不合法"
    exit 1
fi

for cmd in docker df free awk ss curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        alert "缺少依赖: $cmd"
        exit 1
    fi
done

log "========== LogOps 自动巡检开始 =========="

# 1. 磁盘检查
disk=$(df -P / | awk 'NR==2 {
    gsub(/%/, "", $5)
    print $5
}')

if [[ ! $disk =~ ^[0-9]+$ ]]; then
    alert "无法获取磁盘使用率"
elif (( disk > DISK_LIMIT )); then
    alert "磁盘占用 ${disk}% 超过阈值 ${DISK_LIMIT}%"
else
    log "OK: 磁盘占用 ${disk}%，阈值 ${DISK_LIMIT}%"
fi

# 2. 内存检查
mem_result=$(free -b | awk -v limit="$MEM_LIMIT" '
    /^Mem:/ && $2 > 0 && NF >= 7 {
        p = ($2 - $7) / $2 * 100
        printf "%.2f %d\n", p, (p > limit)
    }
')

if [[ -z $mem_result ]]; then
    alert "无法获取内存使用率"
else
    read -r mem mem_over <<< "$mem_result"

    if (( mem_over == 1 )); then
        alert "内存占用 ${mem}% 超过阈值 ${MEM_LIMIT}%"
    else
        log "OK: 内存占用 ${mem}%，阈值 ${MEM_LIMIT}%"
    fi
fi

# 3. 容器运行及健康状态检查
for service in web db; do
    if ! cid=$(docker compose ps -a -q "$service"); then
        alert "$service 容器状态查询失败"
        continue
    fi

    if [[ -z $cid ]]; then
        alert "$service 容器不存在"
        continue
    fi

    if ! state=$(docker inspect --format \
        '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
        "$cid"); then
        alert "$service 容器检查失败"
        continue
    fi

    if [[ $state == "running healthy" ]]; then
        log "OK: $service 容器 $state"
    else
        alert "$service 容器状态异常: $state"
    fi
done

# 4. 宿主机端口检查
if listeners=$(ss -H -lnt "sport = :$WEB_PORT") &&
   [[ -n $listeners ]]; then
    log "OK: Web端口 ${WEB_PORT} 正在监听"
else
    alert "Web端口 ${WEB_PORT} 未监听或查询失败"
fi

# 5. HTTP服务检查
host="$WEB_BIND"
if [[ $host == "0.0.0.0" ]]; then
    host="127.0.0.1"
fi

if response=$(curl -fsS --noproxy '*' \
    --connect-timeout 2 --max-time 3 \
    "http://${host}:${WEB_PORT}/health") &&
    [[ $response == "OK" ]]; then
    log "OK: Web健康接口响应正常"
else
    alert "Web健康接口访问异常"
fi

# 6. 汇总巡检结果
if (( rc == 0 )); then
    log "PASS: 所有巡检项目正常"
else
    log "FAIL: 巡检发现异常，请查看 $ALERT_LOG"
fi

log "========== LogOps 自动巡检结束 =========="
exit "$rc"
