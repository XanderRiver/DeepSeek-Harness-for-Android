#!/system/bin/sh
# dsh-skip-sensitive: 设备绝对路径（/data/adb），模块只在 Android 上运行
#
# 卸载前把挂载摘干净：模块目录一删，upperdir 就没了，已挂的 overlay 会变成
# 「悬空」状态——读 lower 还行，写直接 EIO，umount 也可能卡住，直到重启才恢复。
# 挂载本身活不过重启，所以这不是下次开机的问题。

MODDIR=${0%/*}
. "$MODDIR/bin/lib.sh"

pkill -f dsh-sysd 2>/dev/null
unapply_all
rm -rf "$OVL" 2>/dev/null
exit 0
