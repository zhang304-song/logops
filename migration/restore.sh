#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C TZ=Asia/Shanghai
umask 077
package=$(cd "$(dirname "$0")" && pwd)
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { echo '用法: bash restore.sh --dest 新的Linux绝对目录 [--port 18080]'; }
dest=''
port=18080
while [[ $# -gt 0 ]]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --dest|--port)
            [[ $# -ge 2 && -n $2 && $2 != --* ]] || { usage >&2; exit 2; }
            case "$1" in --dest) dest=$2;; --port) port=$2;; esac
            shift 2 ;;
        *) usage >&2; exit 2 ;;
    esac
done
if [[ $dest != /* || ! $port =~ ^[1-9][0-9]{0,4}$ ]] || (( port <= 1023 || port >= 65536 )); then
    usage >&2
    exit 2
fi
trap 'die "迁移失败，第 $LINENO 行；保留新目录供检查，请勿直接重复导入。"' ERR
for cmd in bash git docker awk sed grep openssl curl ss flock tar gzip sha256sum realpath; do
    command -v "$cmd" >/dev/null || die "缺少依赖: $cmd"
done
[[ $(. /etc/os-release; printf '%s/%s' "$ID" "$VERSION_ID") == ubuntu/22.04 ]] || die '请使用 Ubuntu 22.04'
[[ $(docker version --format '{{.Client.Version}}') == 24.* && $(docker version --format '{{.Server.Version}}') == 24.* ]] || die 'Docker 客户端和服务端均需 24.x'
[[ $(docker compose version --short) == 2.* || $(docker compose version --short) == v2.* ]] || die '需要 Compose v2'
cd "$package"
sha256sum -c SHA256SUMS
case $(uname -m) in x86_64) platform=linux/amd64;; aarch64) platform=linux/arm64;; *) die '不支持的 CPU 架构';; esac
[[ $(cat platform.txt) == "$platform" ]] || die "离线镜像平台是 $(cat platform.txt)，目标机是 $platform"
dest=$(realpath -m -- "$dest")
[[ ! -e $dest && ! -L $dest ]] || die '目标目录已存在，请选一个新的目录'
[[ -z $(ss -H -lnt "sport = :$port") ]] || die "端口 $port 已被占用"
project="logops_migrated_$(date +%Y%m%d%H%M%S)_$$"
# 忽略调用者遗留的 Compose 项目选择变量。
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES COMPOSE_DISABLE_ENV_FILE
unset LOGOPS_WEB_IMAGE WEB_PORT WEB_BIND WEB_INTERNAL_PORT POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD POSTGRES_PORT
docker load -i logops-images.tar.gz
mkdir -p -- "$(dirname "$dest")"
(umask 022; git clone logops-source.bundle "$dest")
cd "$dest"
[[ $(git rev-parse HEAD) == "$(cat "$package/commit.txt")" ]] || die '克隆代码版本不一致'
./init.sh
image="logops-web:migrated-${project#logops_migrated_}"
docker tag "$(cat "$package/web-image.txt")" "$image"
{
    printf '\n# 本机迁移隔离设置\n'
    cat "$package/settings.env"
    printf 'COMPOSE_PROJECT_NAME=%s\nLOGOPS_WEB_IMAGE=%s\nWEB_BIND=127.0.0.1\nWEB_PORT=%s\n' "$project" "$image" "$port"
} >> .env
chmod 600 .env
# 严格 umask 用于密码文件；业务归档须恢复其原有读取权限。
tar --no-same-owner --same-permissions -xzf "$package/runtime-data.tar.gz"
sha256sum -c "$package/runtime-files.sha256"
# 创建脚本时的 umask 不影响 nginx 对挂载报告的读取。
chmod 755 data data/logs out conf
mkdir -p backups
chmod 700 backups
set -a
source ./.env
set +a
docker compose config -q
docker compose up -d --no-build --pull never --wait --wait-timeout "$HEALTH_TIMEOUT"
docker compose exec -T db sh -ec 'exec pg_restore --clean --if-exists --no-owner --no-acl --exit-on-error --single-transaction -U "$POSTGRES_USER" -d "$POSTGRES_DB" -p "$PGPORT"' \
    < "$package/database.dump"
mkdir -p backups/migration-check
docker compose exec -T db sh -ec 'exec psql -X -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -p "$PGPORT"' \
    < "$package/business-snapshot.sql" > backups/migration-check/restored.txt
cmp "$package/business-reference.txt" backups/migration-check/restored.txt || die '数据库内容校验失败'
./check.sh
curl -fsS --noproxy '*' "http://127.0.0.1:$port/report/summary.csv" -o backups/migration-check/download.csv
cmp out/summary.csv backups/migration-check/download.csv || die '网页下载内容与报告不一致'
printf 'PASS: 文件哈希、数据库全部业务记录、容器健康和 HTTP 下载均通过\n'
printf '新目录: %s\n访问地址: http://127.0.0.1:%s\n' "$dest" "$port"
echo '尚未安装 Cron。仅当准备由此副本接管正式任务时，才在新目录执行 ./install_cron.sh。'
