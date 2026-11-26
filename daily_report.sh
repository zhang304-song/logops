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
    echo "用法: $0 [--date YYYY-MM-DD]"
    echo "默认处理前一天的模拟访问日志"
}

trap 'die "每日任务执行失败，第 $LINENO 行"' ERR

# 1. 确定报告日期
report_date=$(date -d yesterday +%F)

if [[ $# -gt 0 ]]; then
    case "$1" in
        --help|-h)
            usage
            exit 0
            ;;
        --date)
            if [[ $# -ne 2 ]]; then
                usage >&2
                exit 2
            fi
            report_date=$2
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
fi

if [[ ! $report_date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
   ! canonical=$(date -d "$report_date" +%F 2>/dev/null) ||
   [[ $canonical != "$report_date" ]]; then
    echo "ERROR: 日期不合法" >&2
    exit 2
fi

if [[ $report_date > $(date -d yesterday +%F) ]]; then
    echo "ERROR: 只能分析已经结束的日期" >&2
    exit 2
fi

# 2. 初始化每日任务目录
mkdir -p data/logs/daily out/history

# 防止多个每日任务同时执行
command -v flock >/dev/null || die "缺少 flock"

exec 9>out/.daily.lock
flock -w 30 9 || die "已有每日任务正在执行"

log "========== 每日日志分析开始 =========="
log "统计日期: $report_date"

# 3. 准备每日模拟日志
seed=${report_date//-/}
count=$((80000 + (10#$seed * 7919) % 40001))

source_log="data/logs/daily/access-${report_date}.log"

# 11月26日复用原有固定实验数据
if [[ $report_date == "2026-11-26" ]]; then
    source_log="data/logs/access.log"
    count=100000
    seed=42
fi

if [[ -f "$source_log" ]]; then
    log "已有模拟日志，跳过生成"
else
    ./generate_logs.sh \
        --count "$count" \
        --date "$report_date" \
        --seed "$seed" \
        --out "$source_log"
fi

[[ -s "$source_log" ]] || die "日志文件为空"

# 4. 验证日志日期
nginx_date=$(date -d "$report_date" +%d/%b/%Y)

awk -v prefix="[$nginx_date:" '
    index($4, prefix) != 1 {bad++}
    END {exit !(NR > 0 && bad == 0)}
' "$source_log" || die "日志日期与统计日期不一致"

actual=$(wc -l < "$source_log")
log "模拟日志数量: $actual"

# 5. 分析日志并归档
archive="out/history/$report_date"
mkdir -p "$archive"

./analyze.sh \
    --log "$source_log" \
    --top 10 \
    --out "$archive"

log "报告归档完成: $archive"

# 6. 数据库入库
./import_report.sh \
    "$report_date" \
    "$source_log" \
    "$archive/summary.csv"

# 7. 更新最新报告
latest=""

if [[ -f out/latest_date.txt ]]; then
    latest=$(cat out/latest_date.txt)
fi

if [[ -z $latest ||
      $report_date > $latest ||
      $report_date == "$latest" ]]; then

    for file in report.md summary.csv errors_5xx.log; do
        cp -- "$archive/$file" "out/$file.tmp"
        chmod 644 "out/$file.tmp"
        mv -fT -- "out/$file.tmp" "out/$file"
    done

    printf '%s\n' "$report_date" > out/latest_date.txt.tmp
    mv -fT out/latest_date.txt.tmp out/latest_date.txt

    log "Web看板已更新: $report_date"
else
    log "历史日报补录完成，保留更新日期的看板"
fi

log "PASS: 每日日志分析及入库成功"
log "========== 每日日志分析结束 =========="
