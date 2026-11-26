#!/bin/sh
set -eu

export LC_ALL=C
ROOTFS=/rootfs

mkdir -p "$ROOTFS"

# 复制实际文件并保留文件权限
copy_file() {
    src="$1"
    dst="$ROOTFS$2"

    mkdir -p "$(dirname "$dst")"
    cp -pL "$src" "$dst"
    echo "[COPY] $2"
}

# 提取可执行程序及其动态链接库
copy_program() {
    program="$1"
    destination="$2"

    binary=$(command -v "$program")

    echo "===== 提取程序：$program ====="

    copy_file "$binary" "$destination"

    dependencies=$(ldd "$binary")

    case "$dependencies" in
        *"not found"*)
            echo "ERROR: $program 存在缺失依赖" >&2
            exit 1
            ;;
    esac

    libraries=$(printf '%s\n' "$dependencies" |
        awk '
            $2 == "=>" && $3 ~ /^\// {print $3}
            $1 ~ /^\// {print $1}
        ')

    for library in $libraries; do
        copy_file "$library" "$library"
    done
}

# 提取必要运行程序与验证工具
copy_program nginx /usr/sbin/nginx
copy_program sh /bin/sh
copy_program envsubst /usr/bin/envsubst
copy_program curl /usr/bin/curl
copy_program id /usr/bin/id
copy_program whoami /usr/bin/whoami
copy_program ls /usr/bin/ls

# 补充可能动态加载的系统库
for library in \
    /lib/*-linux-gnu/libnss_files.so.2 \
    /lib/*-linux-gnu/libnss_dns.so.2
do
    if [ -f "$library" ]; then
        copy_file "$library" "$library"
    fi
done

# 创建必要的运行目录
mkdir -p \
    "$ROOTFS/etc/nginx" \
    "$ROOTFS/etc/logops/conf" \
    "$ROOTFS/usr/share/nginx/html" \
    "$ROOTFS/usr/local/bin" \
    "$ROOTFS/var/lib/logops/report" \
    "$ROOTFS/var/lib/logops/logs" \
    "$ROOTFS/var/log/nginx" \
    "$ROOTFS/var/cache/nginx" \
    "$ROOTFS/var/run" \
    "$ROOTFS/tmp"

chmod 1777 "$ROOTFS/tmp"
chown 101:101 "$ROOTFS/var/cache/nginx"

# 保留必要的用户和用户组
getent passwd root nginx > "$ROOTFS/etc/passwd"
getent group root nginx > "$ROOTFS/etc/group"

printf '%s\n' \
    'passwd: files' \
    'group: files' \
    'hosts: files dns' \
    > "$ROOTFS/etc/nsswitch.conf"

# 配置标准输出日志
ln -sf /dev/stdout "$ROOTFS/var/log/nginx/access.log"
ln -sf /dev/stderr "$ROOTFS/var/log/nginx/error.log"

# 复制必要配置及项目文件
copy_file /etc/nginx/mime.types /etc/nginx/mime.types

copy_file /src/index.html \
    /usr/share/nginx/html/index.html

copy_file /src/nginx.conf \
    /etc/logops/conf/nginx.conf

copy_file /src/web-entrypoint.sh \
    /usr/local/bin/logops-web-entrypoint

chmod 755 "$ROOTFS/usr/local/bin/logops-web-entrypoint"

# 检查启动脚本语法
sh -n "$ROOTFS/usr/local/bin/logops-web-entrypoint"

echo "===== 最小化运行环境组装完成 ====="
du -sh "$ROOTFS"

echo "===== 文件数量 ====="
find "$ROOTFS" -type f | wc -l