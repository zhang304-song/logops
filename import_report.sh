#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")"

usage() {
    echo "用法: $0 YYYY-MM-DD 日志文件 CSV文件"
}

# 参数检查
if [[ $# -eq 1 && $1 == "--help" ]]; then
    usage
    exit 0
fi

if [[ $# -ne 3 ]]; then
    usage >&2
    exit 2
fi

report_date=$1
source_log=$2
csv=$3

# 日期格式检查
if [[ ! $report_date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
   ! canonical=$(LC_ALL=C date -d "$report_date" +%F 2>/dev/null) ||
   [[ $canonical != "$report_date" ]]; then
    echo "ERROR: 日期格式错误" >&2
    exit 2
fi

# 输入文件检查
if [[ ! -f "$source_log" || ! -r "$source_log" ||
      ! -f "$csv" || ! -r "$csv" || ! -s "$csv" ]]; then
    echo "ERROR: 日志或CSV文件不可用" >&2
    exit 1
fi

# CSV表头检查
if [[ $(head -n 1 "$csv") != "category,key,value" ]]; then
    echo "ERROR: CSV表头不正确" >&2
    exit 1
fi

if grep -Fxq '\.' "$csv"; then
    echo "ERROR: CSV包含非法结束标记" >&2
    exit 1
fi

# 与备份/迁移共用写入锁，也覆盖单独调用本脚本的情况。
mkdir -p out
exec 7>>out/.import.lock
flock -w 30 7 || { echo 'ERROR: 数据库导入或快照任务正在执行' >&2; exit 1; }

# 通过数据库事务完成数据导入
{
    cat <<'SQL'
BEGIN;

CREATE TEMP TABLE staging_metrics (
    category TEXT NOT NULL,
    metric_key TEXT NOT NULL,
    metric_value BIGINT NOT NULL CHECK (metric_value >= 0),
    PRIMARY KEY (category, metric_key)
) ON COMMIT DROP;

COPY staging_metrics
FROM STDIN WITH (FORMAT csv, HEADER true);
SQL

    awk '{print}' "$csv" || exit 1
    printf '%s\n' '\.'

    cat <<'SQL'
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM staging_metrics
        WHERE category = 'overview'
        AND metric_key IN
        ('total_requests', 'unique_ips', 'errors_5xx')) <> 3
    THEN
        RAISE EXCEPTION '缺少必要统计指标';
    END IF;
END $$;

INSERT INTO report_runs
    (report_date, source_log)
VALUES
    (:'report_date'::date, :'source_log')
ON CONFLICT (report_date)
DO UPDATE SET
    source_log = EXCLUDED.source_log,
    recorded_at = CURRENT_TIMESTAMP;

DELETE FROM report_metrics
WHERE report_date = :'report_date'::date;

INSERT INTO report_metrics
    (report_date, category, metric_key, metric_value)
SELECT
    :'report_date'::date,
    category,
    metric_key,
    metric_value
FROM staging_metrics;

COMMIT;
SQL
} | docker compose exec -T db sh -c '
    exec psql -X -v ON_ERROR_STOP=1 \
        -U "$POSTGRES_USER" \
        -d "$POSTGRES_DB" \
        -p "$PGPORT" \
        -v report_date="$1" \
        -v source_log="$2"
' sh "$report_date" "$source_log"

echo "PASS: $report_date 日志统计数据入库成功"
