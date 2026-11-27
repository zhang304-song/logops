#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"
export LC_ALL=C TZ=Asia/Shanghai
umask 077
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { echo '用法: ./export_migration.sh [--out 新目录]'; }
out="$(dirname "$PWD")/logops-migration-$(date +%Y%m%d-%H%M%S)"
case "${1:-}" in
    '') [[ $# == 0 ]] || { usage >&2; exit 2; } ;;
    --help|-h) [[ $# == 1 ]] || { usage >&2; exit 2; }; usage; exit 0 ;;
    --out) [[ $# == 2 && -n $2 && $2 != --* ]] || { usage >&2; exit 2; }; out=$2 ;;
    *) usage >&2; exit 2 ;;
esac
trap 'die "迁移导出失败，第 $LINENO 行"' ERR
for cmd in git docker tar gzip sha256sum realpath flock; do
    command -v "$cmd" >/dev/null || die "缺少依赖: $cmd"
done
[[ -z $(git status --porcelain) ]] || die '请先提交代码再导出'
[[ -r .env ]] || die '缺少 .env'
source ./.env
[[ $(docker version --format '{{.Server.Version}}') == 24.* ]] || die '请在 Docker 24 服务端导出'
branch=$(git symbolic-ref --short HEAD)
out=$(realpath -m -- "$out")
case "$out/" in "$PWD/"*) die '输出必须位于项目目录外';; esac
[[ ! -e $out && ! -L $out ]] || die "输出目录已存在: $out"
mkdir -p -- "$(dirname "$out")"
work=$(mktemp -d "$(dirname "$out")/.logops-migration.XXXXXX")
trap 'if [[ -n $work ]]; then rm -rf -- "$work"; fi' EXIT

# 按部署、日报、数据库写入顺序获取锁，保证备份与参考记录一致。
exec 8>>out/.deploy.lock
flock -w 30 8 || die '无法获取部署锁'
exec 9>>out/.daily.lock
flock -w 30 9 || die '无法获取日报锁'
exec 7>>out/.import.lock
flock -w 30 7 || die '无法获取数据库写入锁'
for service in web db; do
    cid=$(docker compose ps -q "$service")
    [[ -n $cid ]] || die "$service 未运行"
    [[ $(docker inspect --format '{{.State.Status}} {{.State.Health.Status}}' "$cid") == 'running healthy' ]] || die "$service 不健康"
done
git bundle create "$work/logops-source.bundle" HEAD "$branch"
git bundle verify "$work/logops-source.bundle"
git archive --prefix=logops/ HEAD | gzip > "$work/logops-source.tar.gz"
cp migration/restore.sh "$work/restore.sh"
cp migration/迁移说明.txt "$work/迁移说明.txt"
cp migration/business-snapshot.sql "$work/business-snapshot.sql"
git rev-parse HEAD > "$work/commit.txt"
docker image inspect --format '{{.Id}}' "${LOGOPS_WEB_IMAGE:-logops-web:multi-r2}" > "$work/web-image.txt"
[[ $(docker inspect --format '{{.Image}}' "$(docker compose ps -q web)") == "$(cat "$work/web-image.txt")" ]] || die '当前运行镜像与标签不一致'
docker image inspect --format '{{.Os}}/{{.Architecture}}' "$(cat "$work/web-image.txt")" > "$work/platform.txt"
printf '%s\n' nginx:1.31.8 nginx:alpine postgres:16-alpine \
    logops-web:baseline-r2 logops-web:alpine-r2 "${LOGOPS_WEB_IMAGE:-logops-web:multi-r2}" | sort -u > "$work/image-list.txt"
mapfile -t images < "$work/image-list.txt"
docker image inspect "${images[@]}" >/dev/null
docker save "${images[@]}" | gzip > "$work/logops-images.tar.gz"

docker compose exec -T db sh -ec 'exec pg_dump -Fc --no-owner --no-acl -U "$POSTGRES_USER" -d "$POSTGRES_DB" -p "$PGPORT"' > "$work/database.dump"
docker compose exec -T db sh -ec 'exec psql -X -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -p "$PGPORT"' \
    < migration/business-snapshot.sql > "$work/business-reference.txt"
docker compose exec -T db pg_restore --list < "$work/database.dump" > "$work/database-toc.txt"

# 仅允许非密码设置进入迁移配置；目标机重新生成密码。
for key in WEB_INTERNAL_PORT POSTGRES_DB POSTGRES_USER POSTGRES_PORT DISK_THRESHOLD MEM_THRESHOLD REPORT_RETENTION_DAYS HEALTH_TIMEOUT; do
    printf '%s=%q\n' "$key" "${!key}" >> "$work/settings.env"
done
# 业务文件（不含 .env、SSH 凭据和宿主机 Docker 目录）。不复制运行锁。
tar --exclude='*.tmp' --exclude='out/.*lock' -czf "$work/runtime-data.tar.gz" data out backups
(
    cd "$work"
    mkdir manifest-state
    tar -xzf runtime-data.tar.gz -C manifest-state
    cd manifest-state
    find data out backups -type f -print0 | sort -z | xargs -0 -r sha256sum > ../runtime-files.sha256
    cd ..
    rm -rf -- manifest-state
    sha256sum -- * > SHA256SUMS
    sha256sum -c SHA256SUMS
)
mv -T -- "$work" "$out"
work=''
printf 'PASS: 带数据迁移包已生成: %s\n' "$out"
