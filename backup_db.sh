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
    echo "用法: $0 [--help]"
    echo "功能: PostgreSQL 数据库全量备份"
    echo "备份目录: backups/db/"
}

if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && $1 == "--help" ]]; then
        usage
        exit 0
    fi
    usage >&2
    exit 2
fi

trap 'die "数据库备份失败，第 $LINENO 行"' ERR

# 1. 检查环境与目录
[[ -r .env ]] || die "缺少 .env"

for path in backups backups/db out; do
    [[ ! -L "$path" ]] || die "目录异常: $path"
done

mkdir -p backups/db out
chmod 700 backups backups/db

# 避免与部署、恢复及每日入库任务冲突
exec 8>>out/.deploy.lock
flock -w 30 8 || die "无法获取部署文件锁"

exec 9>>out/.daily.lock
flock -w 30 9 || die "无法获取每日任务文件锁"

# 单独运行 import_report.sh 也必须等待，避免 dump 与参考记录跨越一次写入。
exec 7>>out/.import.lock
flock -w 30 7 || die "无法获取数据库导入文件锁"

# 2. 检查数据库状态
cid=$(docker compose ps -q db)

[[ -n "$cid" ]] || die "数据库容器未运行"

state=$(docker inspect --format \
    '{{.State.Status}} {{.State.Health.Status}}' "$cid")

[[ $state == "running healthy" ]] \
    || die "数据库容器状态异常: $state"

# 3. 创建临时备份目录
root="backups/db"
version="$(date '+%Y%m%d-%H%M%S')-$$"
dest="$root/backup-$version"

tmp=$(mktemp -d "$root/.backup.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

log "========== 数据库全量备份开始 =========="

# 4. 执行全量备份
log "开始导出数据库结构及数据"

docker compose exec -T db sh -ec '
    exec pg_dump \
        --format=custom \
        --username="$POSTGRES_USER" \
        --dbname="$POSTGRES_DB" \
        --port="$PGPORT"
' > "$tmp/database.dump"

[[ -s "$tmp/database.dump" ]] \
    || die "数据库备份文件为空"

log "PASS: 数据库全量导出成功"

# 5. 保存备份时的业务数据，用于恢复验证
docker compose exec -T db sh -ec '
    exec psql -X -q -v ON_ERROR_STOP=1 \
        -U "$POSTGRES_USER" \
        -d "$POSTGRES_DB" \
        -p "$PGPORT"
' > "$tmp/reference.txt" <<'SQL'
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

log "PASS: 数据库参考记录导出成功"

# 6. 检查备份文件结构
docker compose exec -T db pg_restore --list \
    < "$tmp/database.dump" \
    > "$tmp/toc.txt"

[[ -s "$tmp/toc.txt" ]] \
    || die "无法读取备份目录"

log "PASS: 数据库备份结构检查通过"

# 7. 生成并验证文件哈希
(
    cd "$tmp"

    sha256sum database.dump reference.txt toc.txt \
        > SHA256SUMS

    sha256sum -c SHA256SUMS
)

# 8. 保存正式备份
[[ ! -e "$dest" && ! -L "$dest" ]] \
    || die "备份目录已存在"

mv -T -- "$tmp" "$dest"

log "备份保存位置: $dest"

ls -lh "$dest"

log "PASS: 数据库全量备份成功"
log "========== 数据库全量备份结束 =========="
