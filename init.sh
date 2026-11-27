#!/usr/bin/env bash
set -Eeuo pipefail

# 切换到脚本所在的项目根目录
cd "$(dirname "$0")"

# 统一日志输出函数
log() {
    printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

# 错误处理函数
die() {
    log "错误：$*" >&2
    exit 1
}

# 捕获未预期的执行错误
trap 'die "脚本第 $LINENO 行执行失败"' ERR

# 使用说明
usage() {
    echo "用法：./init.sh [--help]"
    echo "功能：检查依赖、创建目录、生成环境变量配置。"
}

# 1. 参数检查

if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && ( "$1" == "--help" || "$1" == "-h" ) ]]; then
        usage
        exit 0
    else
        usage >&2
        exit 2
    fi
fi

# 2. 检查系统依赖

log "开始检查系统依赖..."

for cmd in bash docker awk sed grep openssl curl ss flock df free \
    sort uniq wc date git tar gzip sha256sum realpath cmp; do
    command -v "$cmd" >/dev/null 2>&1 \
        || die "缺少依赖：$cmd"

    log "依赖检查通过：$cmd"
done

# 检查 Docker Compose
docker compose version >/dev/null 2>&1 \
    || die "Docker Compose 不可用"

# 检查 Docker 服务及用户权限
docker ps >/dev/null 2>&1 \
    || die "Docker 服务不可用或当前用户权限不足"

log "Docker 与 Compose 检查通过"

# 3. 创建项目目录

log "开始创建项目目录..."

for dir in data/logs out conf backups web tests; do
    if [[ -d "$dir" ]]; then
        log "$dir 已存在，跳过"
    else
        mkdir -p "$dir"
        log "已创建目录：$dir"
    fi
done

# 限制数据库备份目录的访问权限
chmod 700 backups

# 4. 生成环境变量配置

if [[ -f .env ]]; then
    log ".env 已存在，跳过"
else
    # 检查配置模板是否存在
    [[ -f .env.example ]] \
        || die "缺少 .env.example 配置模板"

    # 检查密码占位符
    grep -qx 'POSTGRES_PASSWORD=CHANGE_ME' .env.example \
        || die "配置模板缺少密码占位符"

    # 生成随机数据库密码
    password=$(openssl rand -hex 24)

    # 创建权限受限的临时文件
    tmp=$(mktemp .env.XXXXXX.tmp)
    trap 'rm -f -- "$tmp"' EXIT

    # 替换密码占位符
    sed "s/^POSTGRES_PASSWORD=CHANGE_ME$/POSTGRES_PASSWORD=$password/" \
        .env.example > "$tmp"

    # 设置配置文件权限
    chmod 600 "$tmp"

    # 创建正式配置文件，不覆盖已有文件
    if ln "$tmp" .env; then
        log ".env 配置文件已生成"
        log "数据库随机密码已生成"
    elif [[ -f .env ]]; then
        log ".env 已存在，跳过"
    else
        die ".env 配置文件生成失败"
    fi
fi

# 5. 初始化结束

log "LogOps 初始化完成"
