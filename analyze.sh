#!/usr/bin/env bash
set -Eeuo pipefail

# 切换到项目根目录
cd "$(dirname "$0")"

# 统一排序与数字格式
export LC_ALL=C

# 日志输出函数
log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

# 错误处理函数
die() {
    log "错误：$*" >&2
    exit 1
}

trap 'die "脚本第 $LINENO 行执行失败"' ERR

# 使用说明
usage() {
    echo '用法：./analyze.sh --log FILE --top N --out DIR'
}

# 1. 参数解析

log_file=""
top=""
out=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --log|--top|--out)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || {
                usage >&2
                exit 2
            }

            case "$1" in
                --log) log_file="$2" ;;
                --top) top="$2" ;;
                --out) out="$2" ;;
            esac

            shift 2
            ;;

        --help|-h)
            usage
            exit 0
            ;;

        *)
            usage >&2
            exit 2
            ;;
    esac
done

# 检查参数完整性与合法性
[[ -n "$log_file" && -n "$out" && "$top" =~ ^[1-9][0-9]{0,5}$ ]] || {
    usage >&2
    exit 2
}

# 2. 日志文件与格式检查

[[ -f "$log_file" && -r "$log_file" ]] \
    || die "日志文件不存在或不可读：$log_file"

[[ -s "$log_file" ]] \
    || die "日志文件为空：$log_file"

log "开始检查日志格式..."

# 检查日志的时间、请求方法、协议和状态码
awk '
NF < 10 ||
$4 !~ /^\[[^:]+:([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$/ ||
$5 !~ /^[+-][0-9][0-9][0-9][0-9]\]$/ ||
$6 !~ /^"[A-Z]+$/ ||
$8 !~ /^HTTP\/[0-9.]+"$/ ||
$9 !~ /^[1-5][0-9][0-9]$/ {
    printf "日志格式异常：第 %d 行\n", NR > "/dev/stderr"
    exit 1
}
' < "$log_file" || die "日志格式检查失败"

# 创建输出目录
mkdir -p -- "$out"

# 防止输出文件覆盖原始日志
for name in report.md summary.csv errors_5xx.log; do
    [[ ! "$log_file" -ef "$out/$name" ]] \
        || die "输出文件不能覆盖输入日志"
done

# 创建临时工作目录
tmp=$(mktemp -d -- "$out/.analyze.XXXXXX.tmp")

# 脚本退出时自动清理临时文件
trap 'rm -rf -- "$tmp"' EXIT

# 3. 六类日志指标计算

log "开始统计日志指标..."

# 指标一：总请求数
total=$(awk 'END {print NR}' < "$log_file")

# 指标二：独立IP数量
unique=$(awk '{print $1}' < "$log_file" \
    | sort -u \
    | wc -l)

# 指标三：TOP N热门URL
awk '{print $7}' < "$log_file" \
    | sort \
    | uniq -c \
    | sort -k1,1nr -k2,2 \
    | awk -v n="$top" \
        'NR <= n {printf "%s\t%d\n", $2, $1}' \
    > "$tmp/top.tsv"

# 指标四：HTTP状态码分布
awk '{print $9}' < "$log_file" \
    | sort \
    | uniq -c \
    | awk '{printf "%s\t%d\n", $2, $1}' \
    > "$tmp/status.tsv"

# 指标五：5xx错误日志明细
awk '$9 ~ /^5[0-9][0-9]$/ {print}' \
    < "$log_file" > "$tmp/errors_5xx.log"

# 统计5xx错误总数
errors=$(awk 'END {print NR}' "$tmp/errors_5xx.log")

# 统计各类5xx状态码数量
awk -F '\t' '$1 ~ /^5/ {print}' \
    "$tmp/status.tsv" > "$tmp/errors.tsv"

# 指标六：按小时统计请求数量
awk '
{
    split($4, t, ":")
    hours[t[2]+0]++
}
END {
    for (i = 0; i < 24; i++) {
        printf "%02d:00\t%d\n", i, hours[i]+0
    }
}
' < "$log_file" > "$tmp/hourly.tsv"

# 4. 报表格式转换函数

# 将统计结果转换为Markdown表格
markdown_table() {
    local key value

    printf '| %s | 请求数 |\n|---|---:|\n' "$1"

    while IFS=$'\t' read -r key value; do
        key=${key//|/\\|}
        printf '| %s | %s |\n' "$key" "$value"
    done < "$2"
}

# 将统计结果转换为CSV格式
csv_rows() {
    local key value

    while IFS=$'\t' read -r key value; do
        key=${key//\"/\"\"}
        printf '%s,"%s",%s\n' "$1" "$key" "$value"
    done < "$2"
}

# 5. 生成Markdown分析报告

{
    printf '# LogOps 日志分析报告\n\n'

    printf '生成时间：%s\n\n' "$(date '+%F %T')"

    printf '## 1. 总请求数\n\n%s\n\n' "$total"

    printf '## 2. 独立 IP 数\n\n%s\n\n' "$unique"

    printf '## 3. TOP %s URL\n\n' "$top"
    markdown_table 'URL' "$tmp/top.tsv"

    printf '\n## 4. HTTP 状态码分布\n\n'
    markdown_table '状态码' "$tmp/status.tsv"

    printf '\n## 5. 5xx 错误明细\n\n'
    printf '错误请求总数：%s\n\n' "$errors"
    markdown_table '状态码' "$tmp/errors.tsv"

    printf '\n完整明细见报告附录及 errors_5xx.log。\n'

    printf '\n## 6. 按小时请求趋势\n\n'
    markdown_table '小时' "$tmp/hourly.tsv"

    printf '\n## 附录：全部 5xx 原始日志\n\n'

    if (( errors == 0 )); then
        printf '无 5xx 错误记录。\n'
    else
        sed 's/^/    /' "$tmp/errors_5xx.log"
    fi

} > "$tmp/report.md"

# 6. 生成CSV并保存分析结果

{
    printf 'category,key,value\n'

    printf 'overview,total_requests,%s\n' "$total"
    printf 'overview,unique_ips,%s\n' "$unique"
    printf 'overview,errors_5xx,%s\n' "$errors"

    csv_rows top_url "$tmp/top.tsv"
    csv_rows status "$tmp/status.tsv"
    csv_rows error_status "$tmp/errors.tsv"
    csv_rows hourly "$tmp/hourly.tsv"

} > "$tmp/summary.csv"

# 设置报告文件权限
chmod 644 "$tmp/report.md" \
    "$tmp/summary.csv" \
    "$tmp/errors_5xx.log"

# 保存最终分析结果
for name in report.md summary.csv errors_5xx.log; do
    mv -fT -- "$tmp/$name" "$out/$name"
done

# 输出运行结果
log "总请求数：$total"
log "独立 IP 数：$unique"
log "5xx 错误数：$errors"
log "分析报告：$out/report.md"
log "统计数据：$out/summary.csv"
log "错误明细：$out/errors_5xx.log"
log "日志分析完成"
