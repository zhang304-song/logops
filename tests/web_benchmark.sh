#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export LC_ALL=C

if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && $1 == --help ]]; then
        echo '用法: ./tests/web_benchmark.sh'
        echo '需要先启动 logops-baseline-r2-test、logops-alpine-r2-test、logops-multi-r2-test 三个对照容器。'
        exit 0
    fi
    echo '用法: ./tests/web_benchmark.sh [--help]' >&2
    exit 2
fi
source .env

# 三组测试容器
names=(
    logops-baseline-r2-test
    logops-alpine-r2-test
    logops-multi-r2-test
)

groups=(A B C)
ips=()

# 获取容器内部 IP
for name in "${names[@]}"; do
    ip=$(docker inspect \
        --format '{{(index .NetworkSettings.Networks "bridge").IPAddress}}' \
        "$name")

    test -n "$ip"
    ips+=("$ip")
    echo "$name IP: $ip"
done

# 创建独立的实验结果目录
mkdir -p out/benchmark
dir=$(mktemp -d out/benchmark/web-r2.XXXXXX)
result="$dir/results.csv"

echo "group,resource,round,request,elapsed_s" > "$result"

for resource in summary.csv report.md; do

    # 预热请求
    for ip in "${ips[@]}"; do
        curl --noproxy '*' -fsS --max-time 5 \
            -o /dev/null \
            "http://$ip:$WEB_INTERNAL_PORT/report/$resource"
    done

    # 重复三轮实验
    for round in 1 2 3; do

        # 轮换测试顺序
        for offset in 0 1 2; do
            i=$(( (round - 1 + offset) % 3 ))

            echo "测试 ${groups[$i]} 组：$resource，第 $round 轮"

            for request in $(seq 1 30); do
                elapsed=$(curl --noproxy '*' \
                    -fsS --max-time 5 \
                    -o /dev/null \
                    -w '%{time_total}' \
                    "http://${ips[$i]}:$WEB_INTERNAL_PORT/report/$resource")

                printf '%s,%s,%s,%s,%s\n' \
                    "${groups[$i]}" "$resource" \
                    "$round" "$request" "$elapsed" >> "$result"
            done
        done
    done
done

echo
echo "===== HTTP 响应性能统计 ====="

printf '%-8s %-18s %-10s %s\n' \
    "GROUP" "RESOURCE" "REQUESTS" "AVG_MS"

awk -F, '
    NR > 1 {
        key = $1 SUBSEP $2
        sum[key] += $5
        count[key]++
    }
    END {
        for (key in sum) {
            split(key, a, SUBSEP)
            printf "%-8s %-18s %-10d %.3f\n",
                a[1], a[2], count[key],
                sum[key] / count[key] * 1000
        }
    }
' "$result" | sort

echo
echo "原始实验数据：$result"
echo "全部 HTTP 响应性能测试完成"
