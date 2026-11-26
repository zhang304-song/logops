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
    echo "用法: $0 --backup 备份目录"
    echo "功能: 在独立测试数据库中进行恢复演练"
    echo "不会覆盖正式数据库"
}

if [[ $# -eq 1 && $1 == "--help" ]]; then
    usage
    exit 0
fi

if [[ $# -ne 2 || $1 != "--backup" ]]; then
    usage >&2
    exit 2
fi

trap 'die "数据库恢复失败，第 $LINENO 行"' ERR

# 1. 检查备份文件
backup=$(realpath -e -- "$2")

for file in database.dump reference.txt toc.txt SHA256SUMS; do
    [[ -s "$backup/$file" ]] \
        || die "备份文件缺失: $file"
done

log "========== 数据库恢复演练开始 =========="
log "备份目录: $backup"

(
    cd "$backup"
    sha256sum -c SHA256SUMS
)

log "PASS: 恢复前备份完整性检查通过"

# 2. 获取文件锁
mkdir -p out backups/restore-tests

exec 8>>out/.deploy.lock
flock -w 30 8 || die "无法获取部署文件锁"

exec 9>>out/.daily.lock
flock -w 30 9 || die "无法获取每日任务文件锁"

# 3. 创建独立恢复数据库名称
target="logops_restore_$(date +%Y%m%d_%H%M%S)_$$"

result=$(mktemp -d backups/restore-tests/test.XXXXXX)

created=0

# 仅清理本次实验创建的临时数据库
cleanup() {
    local rc=$?
    trap - EXIT ERR
    set +e

    if (( created == 1 )); then
        if docker compose exec -T db sh -ec '
            case "$1" in
                logops_restore_*) ;;
                *) exit 1 ;;
            esac

            [ "$1" != "$POSTGRES_DB" ] || exit 1

            exec dropdb \
                --if-exists \
                --username="$POSTGRES_USER" \
                --port="$PGPORT" \
                --maintenance-db="$POSTGRES_DB" \
                "$1"
        ' sh "$target"; then
            log "PASS: 临时恢复测试数据库已清理"
        else
            log "ERROR: 临时数据库清理失败" >&2
            rc=1
        fi
    fi

    exit "$rc"
}

trap cleanup EXIT

# 4. 创建空白数据库
docker compose exec -T db sh -ec '
    [ "$1" != "$POSTGRES_DB" ] || exit 1

    exec createdb \
        --username="$POSTGRES_USER" \
        --port="$PGPORT" \
        --maintenance-db="$POSTGRES_DB" \
        --template=template0 \
        "$1"
' sh "$target"

created=1

log "PASS: 独立恢复数据库创建成功"
log "测试数据库: $target"

# 5. 执行全量恢复
docker compose exec -T db sh -ec '
    [ "$1" != "$POSTGRES_DB" ] || exit 1

    exec pg_restore \
        --exit-on-error \
        --single-transaction \
        --username="$POSTGRES_USER" \
        --port="$PGPORT" \
        --dbname="$1"
' sh "$target" < "$backup/database.dump"

log "PASS: 数据库结构及数据恢复成功"

# 6. 导出恢复后的数据
docker compose exec -T db sh -ec '
    exec psql -X -q -v ON_ERROR_STOP=1 \
        -U "$POSTGRES_USER" \
        -d "$1" \
        -p "$PGPORT"
' sh "$target" > "$result/restored.txt" <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;

SET TIME ZONE 'UTC';

COPY (
    SELECT * FROM report_runs
    ORDER BY report_date
) TO STDOUT WITH CSV HEADER;

COPY (
    SELECT * FROM report_metrics
    ORDER BY report_date, category, metric_key
) TO STDOUT WITH CSV HEADER;

COMMIT;
SQL

# 7. 比较备份前后的全部业务记录
sha256sum "$backup/reference.txt" "$result/restored.txt" \
    | tee "$result/comparison.sha256"

cmp -s "$backup/reference.txt" "$result/restored.txt" \
    || die "恢复数据与备份参考记录不一致"

log "PASS: 恢复前后业务数据逐字节完全一致"

# 8. 查询恢复后的统计结果
docker compose exec -T db sh -ec '
    exec psql -X -v ON_ERROR_STOP=1 -P pager=off \
        -U "$POSTGRES_USER" \
        -d "$1" \
        -p "$PGPORT"
' sh "$target" <<'SQL' | tee "$result/verification.txt"
SELECT COUNT(*) AS total_runs FROM report_runs;

SELECT COUNT(*) AS total_metrics FROM report_metrics;

SELECT report_date, metric_value AS total_requests
FROM report_metrics
WHERE category = 'overview'
  AND metric_key = 'total_requests'
ORDER BY report_date;
SQL

log "验证记录保存位置: $result"
log "PASS: 数据库恢复演练成功"
log "========== 数据库恢复演练结束 =========="
