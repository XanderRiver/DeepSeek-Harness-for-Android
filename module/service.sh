#!/system/bin/sh
# dsh-skip-sensitive: 设备绝对路径（/data/adb），模块只在 Android 上运行
#
# 开机后拉起守护进程：它常驻在全局挂载命名空间，dsh-sys 写 dirty 标记后立刻重挂。

MODDIR=${0%/*}
. "$MODDIR/bin/lib.sh"

mkdir -p "$UPPER" "$WHITE" "$OVL" 2>/dev/null

if pgrep -f "dsh-sysd" >/dev/null 2>&1; then
    echo "$(date '+%F %T') daemon already running" >> "$LOG"
    exit 0
fi

setsid sh "$MODDIR/bin/dsh-sysd" >> "$LOG" 2>&1 &
echo "$(date '+%F %T') daemon started pid=$!" >> "$LOG"
