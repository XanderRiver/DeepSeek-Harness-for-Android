#!/system/bin/sh
# dsh-skip-sensitive: 设备绝对路径（/data/adb），模块只在 Android 上运行
#
# 手动安装：把本目录整体复制到 /data/adb/modules/dsh-system，然后重启。
#   sh install.sh            # 安装 / 更新
#   sh install.sh remove     # 卸载

set -u
SRC=$(cd "$(dirname "$0")" && pwd)
DST=/data/adb/modules/dsh-system

[ "$(id -u)" = 0 ] || { echo "需要 root"; exit 1; }

if [ "${1:-}" = "remove" ]; then
    if [ -x "$DST/uninstall.sh" ]; then
        sh "$DST/uninstall.sh"
    fi
    rm -rf "$DST"
    touch /data/adb/modules/.dsh-system-removed 2>/dev/null
    echo "已移除，重启后生效"
    exit 0
fi

mkdir -p "$DST"
for f in module.prop post-fs-data.sh service.sh uninstall.sh; do
    cp -f "$SRC/$f" "$DST/$f"
done
mkdir -p "$DST/bin" "$DST/upper" "$DST/whiteout" "$DST/ovl" "$DST/state" "$DST/queue"
cp -f "$SRC/bin/lib.sh" "$SRC/bin/dsh-sys" "$SRC/bin/dsh-sysd" "$SRC/bin/dsh-sys-client" "$DST/bin/"

chmod 755 "$DST/bin/dsh-sys" "$DST/bin/dsh-sysd" "$DST/bin/dsh-sys-client"
chmod 755 "$DST/post-fs-data.sh" "$DST/service.sh" "$DST/uninstall.sh"
chmod 644 "$DST/module.prop" "$DST/bin/lib.sh"

rm -f "$DST/disable" "$DST/remove" 2>/dev/null

echo "已安装到 $DST"
echo "命令: $DST/bin/dsh-sys status"
echo "DSH 内（chroot）: /opt/dsh-system/bin/dsh-sys"
echo "重启后生效；现在也可以直接跑 dsh-sys apply 立即挂载"
