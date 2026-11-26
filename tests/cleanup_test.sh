#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."

export LC_ALL=C
export TZ=Asia/Shanghai

# 创建独立测试目录
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT

cp cleanup.sh "$sandbox/"
cd "$sandbox"

# 测试配置，不使用真实数据库密码
printf 'REPORT_RETENTION_DAYS=7\n' > .env

old=$(date -d '8 days ago' +%F)
boundary=$(date -d '7 days ago' +%F)
recent=$(date -d '1 day ago' +%F)

echo "独立测试目录: $sandbox"
echo "过期日期: $old"
echo "边界日期: $boundary"
echo "近期日期: $recent"

# 构造三类历史数据
mkdir -p data/logs/daily

for day in "$old" "$boundary" "$recent"; do
    printf '模拟访问日志\n' \
        > "data/logs/daily/access-$day.log"

    mkdir -p "out/history/$day"
    printf '模拟历史报告\n' \
        > "out/history/$day/report.md"

    mkdir -p "out/container_logs/$day"
    printf '模拟容器运行日志\n' \
        > "out/container_logs/$day/web.log"
done

# 构造不允许被清理的文件
mkdir -p out/baseline out/benchmark

printf '固定实验日志\n' > data/logs/access.log
printf '基准报告\n' > out/baseline/report.md
printf '性能实验数据\n' > out/benchmark/results.csv
printf '当前最新报告\n' > out/report.md

sha256sum data/logs/access.log \
    out/baseline/report.md \
    out/benchmark/results.csv \
    out/report.md > protected.sha256

echo "========== 清理预演测试 =========="

./cleanup.sh --dry-run

# 预演后所有历史数据都应存在
for day in "$old" "$boundary" "$recent"; do
    [[ -f "data/logs/daily/access-$day.log" ]]
    [[ -f "out/history/$day/report.md" ]]
    [[ -f "out/container_logs/$day/web.log" ]]
done

echo "PASS: 预演没有删除任何测试数据"

echo "========== 实际清理测试 =========="

./cleanup.sh --apply

# 验证过期数据确实删除
[[ ! -e "data/logs/daily/access-$old.log" ]]
[[ ! -e "out/history/$old" ]]
[[ ! -e "out/container_logs/$old" ]]

echo "PASS: 三项过期数据已删除"

# 验证边界日期及近期数据保留
for day in "$boundary" "$recent"; do
    [[ -f "data/logs/daily/access-$day.log" ]]
    [[ -f "out/history/$day/report.md" ]]
    [[ -f "out/container_logs/$day/web.log" ]]
done

echo "PASS: 七天边界及近期数据全部保留"

# 验证受保护文件内容没有变化
sha256sum -c protected.sha256

echo "PASS: 固定实验数据及重要报告未受影响"

echo "========== 清理幂等性测试 =========="

./cleanup.sh --apply

echo "PASS: 七天清理功能测试全部通过"
