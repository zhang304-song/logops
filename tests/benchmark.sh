#!/usr/bin/env bash
set -euo pipefail

# 切换到项目根目录
cd "$(dirname "$0")/.."

export LC_ALL=C
TIMEFORMAT='%3R'

# 参数检查
if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && "$1" == "--help" ]]; then
        echo "用法：./tests/benchmark.sh"
        echo "功能：测试不同日志规模下的分析性能"
        exit 0
    fi
    echo "用法：./tests/benchmark.sh [--help]" >&2
    exit 2
fi

# 创建独立的实验结果目录
mkdir -p out/benchmark
run_dir=$(mktemp -d out/benchmark/run.XXXXXX)
result="$run_dir/results.csv"

printf 'log_count,run,elapsed_seconds\n' > "$result"

# 遍历四种日志规模
for n in 10000 100000 500000 1000000; do

    file="data/logs/benchmark/access_${n}.log"

    # 准备实验数据
    ./generate_logs.sh --count "$n" --out "$file"

    # 验证日志数量
    if [[ "$(wc -l < "$file")" -ne "$n" ]]; then
        echo "错误：日志数量不正确" >&2
        exit 1
    fi

    echo "========== 日志规模：$n =========="

    # 每种规模重复实验三次
    for run in 1 2 3; do

        if elapsed=$(
            { time ./analyze.sh \
                --log "$file" \
                --top 10 \
                --out "$run_dir/$n" \
                > /dev/null; } 2>&1
        ); then
            if [[ ! "$elapsed" =~ ^[0-9]+[.][0-9]+$ ]]; then
                echo "计时结果异常：$elapsed" >&2
                exit 1
            fi
        else
            echo "实验运行失败：$elapsed" >&2
            exit 1
        fi

        echo "第 $run 次实验：$elapsed 秒"

        printf '%s,%s,%s\n' \
            "$n" "$run" "$elapsed" >> "$result"
    done
done

# 计算平均耗时与吞吐量
echo "日志数量 平均耗时(s) 吞吐量(条/s)"

awk -F, '
NR > 1 {
    sum[$1] += $3
    count[$1]++
}
END {
    for (n in sum) {
        avg = sum[n] / count[n]
        printf "%d %.3f %.0f\n", n, avg, n/avg
    }
}
' "$result" | sort -n

echo "全部性能测试完成"
echo "实验结果已保存至：$result"
