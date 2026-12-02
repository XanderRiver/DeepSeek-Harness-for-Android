#!/system/bin/sh
# dsh-skip-sensitive: 设备绝对路径（/data/adb），模块只在 Android 上运行
#
# 开机第一阶段：把已保存的改动挂回系统，越早越好（system_server 起来之前）。

MODDIR=${0%/*}
. "$MODDIR/bin/lib.sh"

mkdir -p "$UPPER" "$WHITE" "$OVL" 2>/dev/null
apply_all
