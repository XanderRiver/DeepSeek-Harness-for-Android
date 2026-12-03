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

# 只有 stdout 进界面日志（App 会把 stdout 重定向到 dsh-uninstall.log），
# 细节写到独立 trace 文件，避免同一行被写两遍、多字节字符被截断。
TRACE=$TMP/dsh-uninstall.trace
: > "$TRACE" 2>/dev/null
_say()  { echo "$1: $2"; }
_verb() { echo "$1: $2" >> "$TRACE" 2>/dev/null; }
step()  { _say STEP "$*"; }
ok()    { _say OK "$*"; }
warn()  { _say WARN "$*"; }
fail()  { _say FAIL "$*"; }
die()   { _say FAIL "$*"; _say DONE "__DSH_DONE__ 1"; exit 1; }

step "检查运行环境"
[ "$(id -u)" = "0" ] || die "必须以 root 运行"

# 收掉所有 chroot 里的进程，否则挂载点被占着、umount 一定失败
step "停止服务"
for round in 1 2 3; do
    found=0
    for p in /proc/[0-9]*; do
        [ -r "$p/cmdline" ] || continue
        CMD=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
        case "$CMD" in
            *dsh/lib/bin.js*|*dsh-control.js*|*control.js*|*watchdog.sh*|*ROOTFS*alpine*|*"$ROOTFS"*)
                PID=${p#/proc/}
                [ "$PID" = "$$" ] && continue
                kill -9 "$PID" 2>/dev/null
                _verb SERVICE "kill $PID"
                found=1
                ;;
        esac
    done
    [ "$found" = "0" ] && break
    sleep 1
done
sleep 1
ok "服务已停止"

step "解除挂载"
# 顺序很重要：先解掉最深的，再解 rootfs 里的绑定
for m in workspace root opt/dsh-system sys dev proc; do
    P="$ROOTFS/$m"
    [ -e "$P" ] || continue
    i=0
    while mountpoint -q "$P" 2>/dev/null && [ "$i" -lt 4 ]; do
        umount "$P" 2>/dev/null || umount -l "$P" 2>/dev/null || umount -f "$P" 2>/dev/null
        i=$((i + 1))
        sleep 1
    done
    if mountpoint -q "$P" 2>/dev/null; then
        warn "挂载点仍占用：$m"
    else
        _verb UMOUNT "$m ok"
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
rm -rf "$DH" 2>>"$TRACE"
rm -rf "$WS" 2>>"$TRACE"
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
for m in proc dev sys root workspace; do
    mountpoint -q "$ROOTFS/$m" 2>/dev/null && LEFT="$LEFT rootfs/$m"
done
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    CMD=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
    case "$CMD" in
        *dsh/lib/bin.js*|*control.js*|*watchdog.sh*) LEFT="$LEFT pid${p#/proc/}" ;;
    esac
done

if [ -n "$LEFT" ]; then
    fail "仍有残留:$LEFT"
    fail "详细原因见 $TRACE"
    _say DONE "__DSH_DONE__ 2"
    exit 2
fi
ok "无残留"

_say DONE "__DSH_DONE__ 0"
