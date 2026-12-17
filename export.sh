#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")"

usage() {
    echo "用法: $0 [--out DIR] [--help]"
    echo "导出已提交源码、Git bundle、离线镜像和校验文件。"
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

out="$(dirname "$PWD")/logops-delivery-$(date +%Y%m%d-%H%M%S)"
case "${1:-}" in
    "") [[ $# -eq 0 ]] || { usage >&2; exit 2; } ;;
    --help|-h) [[ $# -eq 1 ]] || { usage >&2; exit 2; }; usage; exit 0 ;;
    --out) [[ $# -eq 2 && -n $2 && $2 != --* ]] || { usage >&2; exit 2; }; out=$2 ;;
    *) usage >&2; exit 2 ;;
esac

for cmd in git docker tar gzip sha256sum realpath; do
    command -v "$cmd" >/dev/null || die "缺少依赖: $cmd"
done
[[ -z $(git status --porcelain) ]] || die "请先提交或保存未提交的修改"
branch=$(git symbolic-ref --short HEAD) || die "请在正常 Git 分支中导出"
out=$(realpath -m -- "$out")
[[ ! -e $out && ! -L $out ]] || die "输出目录已存在: $out"
mkdir -p -- "$(dirname "$out")"
work=$(mktemp -d "$(dirname "$out")/.logops-export.XXXXXX")
trap 'if [[ -n $work ]]; then rm -rf -- "$work"; fi' EXIT

git archive --format=tar --prefix=logops/ HEAD | gzip > "$work/logops-source.tar.gz"
# HEAD 使普通 clone 自动检出当前分支。
git bundle create "$work/logops-source.bundle" HEAD "$branch"
git bundle verify "$work/logops-source.bundle"

if [[ -r .env ]]; then
    source ./.env
fi
image=${LOGOPS_WEB_IMAGE:-logops-web:multi-r2}
printf '%s\n' nginx:1.31.8 postgres:16-alpine "$image" | sort -u > "$work/image-list.txt"
mapfile -t images < "$work/image-list.txt"
docker image inspect "${images[@]}" >/dev/null
docker save "${images[@]}" | gzip > "$work/logops-images.tar.gz"

cat > "$work/DELIVERY.txt" <<'TEXT'
LogOps 离线交付

环境要求为 Ubuntu 22.04、Docker 24、Compose v2。
依赖和详细说明见克隆后的 README.md。

进入本交付目录后执行：
sha256sum -c SHA256SUMS
docker load -i logops-images.tar.gz
git clone logops-source.bundle logops
cd logops
./deploy.sh
./install_cron.sh
./check.sh

新部署默认在所有 IPv4 接口发布 Web 端口。请将入站来源限制到演示网络。
浏览器打开 http://<服务器IP或域名>:8080/，地址与端口按现场配置替换。
已有 .env 的项目请先按 README 核对 WEB_BIND 和 WEB_PORT。
任务书六步现场演示、样例日志生成和故障恢复步骤见 README。
TEXT

(
    cd "$work"
    sha256sum logops-source.tar.gz logops-source.bundle logops-images.tar.gz \
        image-list.txt DELIVERY.txt > SHA256SUMS
    sha256sum -c SHA256SUMS
)
mv -T -- "$work" "$out"
work=""
printf 'PASS: 交付包已生成: %s\n' "$out"
