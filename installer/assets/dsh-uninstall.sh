#!/system/bin/sh
# DSH Android 卸载器 v2 —— 清理 Alpine chroot 方案的全部落盘内容
# 不动系统设置，不动其他应用

DH=/data/local/dsh
ROOTFS=$DH/rootfs
DHOME=$DH/home
BIN=$DH/bin
WS=/data/dsh-workspace
RUN=$DHOME/.dsh-run
TMP=/data/local/tmp

step() { echo "STEP: $*"; }
ok()   { echo "OK: $*"; }
warn() { echo "WARN: $*"; }
fail() { echo "FAIL: $*"; }
die()  { echo "FAIL: $*"; exit 1; }

step "检查运行环境"
[ "$(id -u)" = "0" ] || die "必须以 root 运行"

step "停止服务"
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    CMD=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
    case "$CMD" in
        *dsh/lib/bin.js*|*control.js*)
            PID=${p#/proc/}
            kill "$PID" 2>/dev/null
            echo "  - 结束进程 $PID"
            ;;
    esac
done
sleep 2

step "解除挂载"
for m in opt/dsh-system proc dev sys root workspace; do
    if mountpoint -q "$ROOTFS/$m" 2>/dev/null; then
        umount "$ROOTFS/$m" 2>/dev/null || umount -l "$ROOTFS/$m" 2>/dev/null
    fi
done
ok "挂载已解除"

step "删除开机自启"
rm -f /data/adb/service.d/50-dsh.sh /data/adb/service.d/99-dsh-web.sh
ok "自启已删除"

step "统计工作区"
if [ -d "$WS" ]; then
    N=$(ls -A "$WS" 2>/dev/null | wc -l)
    echo "  - 原有 $N 项"
fi

step "删除文件"
rm -rf "$DH" "$WS"
ok "已删除 $DH 与 $WS"

step "清理缓存"
rm -f "$TMP/dsh-control.js" "$TMP/dsh-web-boot.sh" "$TMP/dsh-web-stop.sh" "$TMP/start-control.sh"
rm -rf "$TMP/debs" "$TMP/Packages.new" "$TMP/Packages.txt" "$TMP/Packages.xz"
ok "缓存已清理"

step "校验清理结果"
LEFT=""
[ -d "$DH" ] && LEFT="$LEFT $DH"
[ -d "$WS" ] && LEFT="$LEFT $WS"
[ -f /data/adb/service.d/50-dsh.sh ] && LEFT="$LEFT 50-dsh.sh"
if mountpoint -q "$ROOTFS/proc" 2>/dev/null; then LEFT="$LEFT rootfs/proc"; fi
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    CMD=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
    case "$CMD" in
        *dsh/lib/bin.js*|*control.js*) LEFT="$LEFT pid${p#/proc/}" ;;
    esac
done

if [ -n "$LEFT" ]; then
    fail "仍有残留:$LEFT"
    exit 2
fi
ok "无残留"

echo "DONE"
