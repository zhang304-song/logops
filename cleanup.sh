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
    echo "用法: $0 [--dry-run | --apply]"
    echo "默认只预演清理，不删除文件"
    echo "保留期限从 .env 读取"
}

trap 'die "清理脚本第 $LINENO 行执行失败"' ERR

# 1. 参数解析
mode="dry-run"

case "${1:-}" in
    "")
        [[ $# -eq 0 ]] || { usage >&2; exit 2; }
        ;;
    --help|-h)
        usage
        exit 0
        ;;
    --dry-run)
        [[ $# -eq 1 ]] || { usage >&2; exit 2; }
        ;;
    --apply)
        [[ $# -eq 1 ]] || { usage >&2; exit 2; }
        mode="apply"
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

# 2. 读取保留期限
[[ -r .env ]] || die "缺少 .env"

source ./.env

days="${REPORT_RETENTION_DAYS:-}"

[[ $days =~ ^[1-9][0-9]{0,2}$ ]] \
    || die "日志保留期限配置不合法"

today=$(date +%F)
cutoff=$(date -d "$today $days days ago" +%F)

# 3. 安全检查
for path in data data/logs out \
    data/logs/daily out/history out/container_logs; do
    [[ ! -L "$path" ]] || die "拒绝清理符号链接目录: $path"
done

mkdir -p out

# 防止清理与每日日志分析同时执行
[[ ! -L out/.daily.lock ]] || die "文件锁路径异常"

exec 9>>out/.daily.lock
flock -w 30 9 || die "无法获取每日任务文件锁"

log "========== 日志与报告清理开始 =========="
log "运行模式: $mode"
log "当前日期: $today"
log "保留期限: $days 天"
log "清理边界: 早于 $cutoff 的历史数据"

eligible=0
deleted=0
kept=0

# 4. 检查并处理单个文件或目录
process_item() {
    local path="$1"
    local item_date="$2"
    local canonical

    [[ ! -L "$path" ]] || {
        log "SKIP: 符号链接 $path"
        return 0
    }

    if [[ ! $item_date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
       ! canonical=$(date -d "$item_date" +%F 2>/dev/null) ||
       [[ $canonical != "$item_date" ]]; then
        log "SKIP: 无法识别日期 $path"
        return 0
    fi

    if [[ $item_date < $cutoff ]]; then
        eligible=$((eligible + 1))

        if [[ $mode == "apply" ]]; then
            if [[ -d "$path" ]]; then
                rm -rf --one-file-system -- "$path"
            else
                rm -f -- "$path"
            fi

            deleted=$((deleted + 1))
            log "DELETE: $path"
        else
            log "DRY-RUN: 待清理 $path"
        fi
    else
        kept=$((kept + 1))
        log "KEEP: $path"
    fi
}

shopt -s nullglob

# 5. 清理每日模拟访问日志
for path in data/logs/daily/access-*.log; do
    [[ -f "$path" ]] || continue

    name=${path##*/}
    item_date=${name#access-}
    item_date=${item_date%.log}

    process_item "$path" "$item_date"
done

# 6. 清理历史报告及容器日志归档
for root in out/history out/container_logs; do
    for path in "$root"/*; do
        [[ -d "$path" ]] || continue

        item_date=${path##*/}
        process_item "$path" "$item_date"
    done
done

# 7. 输出清理结果
log "应清理项目数: $eligible"
log "实际清理项目数: $deleted"
log "保留项目数: $kept"
log "PASS: 清理任务执行完成"
log "========== 日志与报告清理结束 =========="
