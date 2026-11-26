#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"

export LC_ALL=C
export TZ=Asia/Shanghai
umask 077

log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

die() {
    log "ERROR: $*" >&2
    exit 1
}

usage() {
    echo "用法: $0 [--date YYYY-MM-DD]"
    echo "默认归档前一天的容器运行日志"
    echo "指定当天日期时，仅生成截至当前时间的快照"
}

trap 'die "容器日志归档失败，第 $LINENO 行"' ERR

# 1. 日期参数
today=$(date +%F)
day=$(date -d yesterday +%F)

case "${1:-}" in
    "")
        [[ $# -eq 0 ]] || { usage >&2; exit 2; }
        ;;
    --help|-h)
        usage
        exit 0
        ;;
    --date)
        [[ $# -eq 2 ]] || { usage >&2; exit 2; }
        day=$2
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

if [[ ! $day =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
   ! canonical=$(date -d "$day" +%F 2>/dev/null) ||
   [[ $canonical != "$day" || $day > $today ]]; then
    echo "ERROR: 日期不合法" >&2
    exit 2
fi

# 2. 确定日志提取时间范围
start=$(date -d "$day 00:00:00" '+%FT%T%:z')
next=$(date -d "$day +1 day" +%F)
end=$(date -d "$next 00:00:00" '+%FT%T%:z')

kind="daily"

if [[ $day == "$today" ]]; then
    end=$(date '+%FT%T%:z')
    kind="snapshot"
fi

# 3. 创建归档目录
root="out/container_logs"
dest="$root/$day"

for path in out "$root" "$dest"; do
    [[ ! -L "$path" ]] || die "目录异常: $path"
done

mkdir -p "$dest"

# 防止与部署、恢复和清理任务冲突
exec 8>>out/.deploy.lock
flock -w 30 8 || die "无法获取部署文件锁"

exec 9>>out/.daily.lock
flock -w 30 9 || die "无法获取每日任务文件锁"

tmp=$(mktemp -d "$root/.archive.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

log "========== 容器日志归档开始 =========="
log "归档日期: $day"
log "归档类型: $kind"
log "开始时间: $start"
log "结束时间: $end"

# 4. 分别提取两个容器的日志
for service in web db; do
    cid=$(docker compose ps -a -q "$service")

    [[ $cid =~ ^[0-9a-f]{64}$ ]] \
        || die "无法确定 $service 容器"

    name="${service}-${cid:0:12}.${kind}.log"

    if [[ -f "$dest/$name" ]]; then
        log "SKIP: 已存在归档 $dest/$name"
        continue
    fi

    log "正在提取 $service 容器日志"

    if ! docker logs \
        --timestamps \
        --since "$start" \
        --until "$end" \
        "$cid" > "$tmp/$name" 2>&1; then

        cat "$tmp/$name" >&2
        die "$service 日志提取失败"
    fi

    mv -fT -- "$tmp/$name" "$dest/$name"

    lines=$(wc -l < "$dest/$name")

    log "PASS: $service 日志归档完成"
    log "归档文件: $dest/$name"
    log "日志行数: $lines"
done

log "PASS: 容器日志归档任务完成"
log "========== 容器日志归档结束 =========="
