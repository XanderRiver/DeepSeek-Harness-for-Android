#!/system/bin/sh
# KernelSU service.d：开机后拉起控制服务与 DSH web。
# 由 /data/adb/service.d/ 调用，运行身份 root。

T=/data/data/com.termux/files/usr
export PREFIX=$T
export HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin:/system/xbin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp
export DSH_HOME=$HOME/.dsh

LOG=$HOME/.dsh-run/boot.log
mkdir -p "$HOME/.dsh-run"
chown 10406:10406 "$HOME/.dsh-run" 2>/dev/null

echo "=== $(date) boot start ===" >> "$LOG"

# 等系统稳定（网络 / 存储就绪）
sleep 25

# 1. 控制服务
sh /data/local/tmp/start-control.sh >> "$LOG" 2>&1
echo "control: $(tail -1 "$LOG")" >> "$LOG"

# 2. DSH web
sh /data/local/tmp/dsh-web-boot.sh 63615 127.0.0.1 >> "$LOG" 2>&1

echo "=== $(date) boot done ===" >> "$LOG"
chmod 666 "$LOG" 2>/dev/null
