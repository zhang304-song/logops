#!/usr/bin/env bash
set -Eeuo pipefail

# 切换到项目根目录
cd "$(dirname "$0")"

# 默认参数
count=100000
out="data/logs/access.log"
report_date="2026-11-26"
seed=42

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
    echo "用法：./generate_logs.sh [--count N] [--out FILE] [--date YYYY-MM-DD] [--seed N]"
    echo "功能：生成模拟 Nginx 网站访问日志。"
}

# 1. 参数解析

while [[ $# -gt 0 ]]; do
    case "$1" in
        --count)
            [[ $# -ge 2 && "$2" != --* ]] || {
                usage >&2
                exit 2
            }
            count="$2"
            shift 2
            ;;
        --date)
            [[ $# -ge 2 && "$2" != --* ]] || {
                usage >&2
                exit 2
            }
            report_date="$2"
            shift 2
            ;;
        --seed)
            [[ $# -ge 2 && "$2" != --* ]] || {
                usage >&2
                exit 2
            }
            seed="$2"
            shift 2
            ;;
        --out)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || {
                usage >&2
                exit 2
            }
            out="$2"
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

# 检查日志数量是否合法
if ! [[ "$count" =~ ^[1-9][0-9]{0,6}$ ]]; then
    echo "错误：日志数量必须为1至9999999之间的整数" >&2
    exit 2
fi

# 验证日志日期
if [[ ! $report_date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
   ! canonical_date=$(LC_ALL=C date -d "$report_date" +%F 2>/dev/null) ||
   [[ $canonical_date != "$report_date" ]]; then
    echo "错误：日志日期不合法" >&2
    exit 2
fi

# 转换为 Nginx 日志日期格式
log_date=$(LC_ALL=C date -d "$report_date" +%d/%b/%Y)

# 验证随机种子
if [[ ! $seed =~ ^(0|[1-9][0-9]{0,8})$ ]]; then
    echo "错误：随机种子不合法" >&2
    exit 2
fi

# 避免覆盖已有日志
if [[ -e "$out" || -L "$out" ]]; then
    [[ -f "$out" && ! -L "$out" ]] \
        || die "输出路径不是普通文件：$out"
    log "$out 已存在，跳过生成"
    wc -l -- "$out"
    exit 0
fi

mkdir -p -- "$(dirname -- "$out")"

# 创建临时文件
tmp=$(mktemp -- "${out}.XXXXXX.tmp")
trap 'rm -f -- "$tmp"' EXIT

log "开始生成模拟访问日志..."
log "目标日志数量：$count"

# 2. 生成模拟访问日志

LC_ALL=C awk -v count="$count" -v seed="$seed" -v log_date="$log_date" '
BEGIN {
    # 根据参数设置随机种子
    srand(seed)

    # 设置15种网站访问路径
    split("/ /index.html /courses /course/linux /course/docker /login /register /search /profile /download /api/courses /api/news /help /about /contact", urls, " ")

    # 设置24小时的访问量权重
    split("1 1 1 1 1 2 3 5 7 8 8 7 6 7 8 8 9 10 10 9 7 5 3 2", weights, " ")

    total_weight = 0

    for (i = 1; i <= 24; i++) {
        total_weight += weights[i]
    }

    cumulative = 0
    previous = 0

    # 按小时生成日志
    for (hour = 0; hour < 24; hour++) {

        cumulative += weights[hour + 1]
        target = int(count * cumulative / total_weight)
        hourly_count = target - previous

        for (j = 0; j < hourly_count; j++) {

            # 从3500个候选模拟IP中随机选择
            ip = int(rand() * 3500)
            ip3 = int(ip / 254)
            ip4 = ip % 254 + 1

            # 生成按时间排列的访问记录
            seconds = int(j * 3600 / hourly_count)
            minute = int(seconds / 60)
            second = seconds % 60

            # 70%的请求访问前5个热门页面
            if (rand() < 0.7)
                url = urls[1 + int(rand() * 5)]
            else
                url = urls[6 + int(rand() * 10)]

            # 模拟HTTP状态码分布
            r = rand() * 100

            if (r < 82)
                status = 200
            else if (r < 85)
                status = 301
            else if (r < 89)
                status = 304
            else if (r < 95)
                status = 404
            else if (r < 97)
                status = 403
            else if (r < 99)
                status = 500
            else
                status = 503

            # 模拟响应数据大小
            bytes = 300 + int(rand() * 15000)

            if (status == 304)
                bytes = 0

            # 输出Nginx标准访问日志
            printf "10.42.%d.%d - - [%s:%02d:%02d:%02d +0800] \"GET %s HTTP/1.1\" %d %d \"-\" \"LogOps-Simulator/1.0\"\n",
                ip3, ip4, log_date, hour, minute, second,
                url, status, bytes
        }

        previous = target
    }
}
' > "$tmp"

# 3. 验证与保存日志

actual=$(wc -l < "$tmp")

[[ "$actual" -eq "$count" ]] \
    || die "生成的日志数量不正确"

# 模拟数据不包含真实用户隐私
chmod 644 "$tmp"

# 保存正式日志，不覆盖已有文件
ln -T -- "$tmp" "$out" \
    || die "日志文件保存失败"

log "日志生成完成"
log "日志文件：$out"
log "实际日志数量：$actual"
