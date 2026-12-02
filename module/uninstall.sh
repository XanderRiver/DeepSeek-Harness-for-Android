#!/system/bin/sh
# dsh-skip-sensitive: 设备绝对路径（/data/adb），模块只在 Android 上运行
#
# 卸载前把挂载摘干净，否则下次开机会因为 overlay 的 upperdir 消失而报错。

MODDIR=${0%/*}
. "$MODDIR/bin/lib.sh"

pkill -f dsh-sysd 2>/dev/null
unapply_all
rm -rf "$OVL" 2>/dev/null
exit 0
