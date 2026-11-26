#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"

export LC_ALL=C

usage() {
    echo "用法: $0 [--test-daily]"
    echo "安装正式定时任务，可选增加日报调度测试"
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

trap 'die "定时任务配置失败，第 $LINENO 行"' ERR

test_daily=0

case "${1:-}" in
    "")
        [[ $# -eq 0 ]] || { usage >&2; exit 2; }
        ;;
    --help)
        usage
        exit 0
        ;;
    --test-daily)
        [[ $# -eq 1 ]] || { usage >&2; exit 2; }
        test_daily=1
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

systemctl is-active --quiet cron \
    || die "Cron 服务未运行"

[[ $(timedatectl show -p Timezone --value) == "Asia/Shanghai" ]] \
    || die "服务器时区不是 Asia/Shanghai"

[[ $PWD =~ ^/[A-Za-z0-9._/-]+$ ]] \
    || die "项目路径包含不支持的字符"

mkdir -p out

tmp=$(mktemp)
err=$(mktemp)

trap 'rm -f -- "$tmp" "$err"' EXIT

# 保留用户已有的其他定时任务
if ! crontab -l > "$tmp" 2>"$err"; then
    if grep -q '^no crontab for ' "$err"; then
        : > "$tmp"
    else
        cat "$err" >&2
        exit 1
    fi
fi

# 移除旧版 LogOps 定时任务，防止重复安装
sed -i -E '/# LOGOPS_CRON_[A-Z_]+$/d' "$tmp"

# 根据实际项目路径生成正式任务
sed "s|__PROJECT_DIR__|$PWD|g" \
    conf/crontab.template >> "$tmp"

# 可选：增加一次近期日报调度测试
if (( test_daily == 1 )); then
    schedule=$(date -d '+2 minutes' '+%M %H %d %m *')

    printf '%s cd "%s" && PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/bash ./daily_report.sh >> out/cron_daily_test.log 2>&1 # LOGOPS_CRON_DAILY_TEST\n' \
        "$schedule" "$PWD" >> "$tmp"

    echo "临时日报测试调度: $schedule"
fi

crontab "$tmp"

echo "PASS: LogOps 定时任务安装成功"

crontab -l | grep -E '# LOGOPS_CRON_[A-Z_]+$'
