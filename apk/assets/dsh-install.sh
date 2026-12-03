#!/system/bin/sh
# dsh-skip-sensitive: chroot 内部路径
# DeepSeek Harness for Android — Installer Script v3.0 (Ubuntu/glibc)
# Alpine musl → Ubuntu 24.04 glibc + 官方 Node.js (解决 SEGV)

set -euo pipefail

DH=/data/local/dsh
ROOTFS=$DH/rootfs
DHOME=$DH/home
BIN=$DH/bin
RUN=$DHOME/.dsh-run
WS=/data/dsh-workspace
TMP=/data/local/tmp
SYS_MOD=/data/adb/modules/dsh-system

TRACE=$TMP/dsh-install.trace
mkdir -p "$TMP" "$DH" 2>/dev/null

step() { echo "▶ $1"; }
ok()   { echo "✓ $1"; }
warn() { echo "⚠ $1" >&2; }
die()  { echo "✗ $1" >&2; echo "__DSH_DONE__ 1" >&2; exit 1; }

# 自清理：同名脚本已存在进程则杀掉（避免双重执行）
running=0
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    case "$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)" in
        *"/sh "*"dsh-install.sh"*) 
            pid=${p#/proc/}
            [ "$pid" = "$$" ] && continue
            kill "$pid" 2>/dev/null && running=1
            ;;
    esac
done
[ "$running" = 1 ] && { warn "killed stale installer"; sleep 2; }

# 内核态日志（方便定位改写错误）
PS4='+$LINENO '
exec 2>>"$TRACE"
set -x

[ "$(id -u)" = "0" ] || die "must run as root (got uid=$(id -u))"
[ "$(getprop ro.product.cpu.abi)" = "arm64-v8a" ] || die "unsupported ABI: $(getprop ro.product.cpu.abi)"

# 找 chroot 命令：优先 /system，KSU/Magisk busybox 次之
CHROOT=""
command -v chroot >/dev/null 2>&1 && CHROOT=chroot
[ -z "$CHROOT" ] && [ -x /data/adb/ksu/bin/busybox ] && CHROOT="/data/adb/ksu/bin/busybox chroot"
[ -z "$CHROOT" ] && [ -x /data/adb/magisk/busybox ] && CHROOT="/data/adb/magisk/busybox chroot"
[ -z "$CHROOT" ] && die "no chroot command"

# chroot 内运行命令（环境变量带 PATH）
crun() {
    $CHROOT "$ROOTFS" /usr/bin/env -i \
        HOME=/root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 "$@"
}

# 挂载工作区：先清自引用软链和历史叠加挂载
mount_ws() {
    local ws_link="$ROOTFS/data/dsh-workspace"
    [ -L "$ws_link" ] && { rm -f "$ws_link" 2>/dev/null; }
    local c=0
    while mountpoint -q "$ws_link" 2>/dev/null; do
        umount "$ws_link" 2>/dev/null || break
        c=$((c+1))
        [ $c -gt 300 ] && die "cannot umount stacked workspace (tried 300x)"
    done
    mkdir -p "$WS" "$ws_link" 2>/dev/null
    mount --bind "$WS" "$ws_link" || die "failed to mount workspace"
    ok "workspace mounted: $WS → $ws_link"
}

# 挂载所有必要的文件系统
mount_all() {
    mountpoint -q "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc"
    mountpoint -q "$ROOTFS/dev" 2>/dev/null || mount --bind /dev "$ROOTFS/dev"
    mountpoint -q "$ROOTFS/dev/shm" 2>/dev/null || mount -t tmpfs -o size=64m tmpfs "$ROOTFS/dev/shm"
    mountpoint -q "$ROOTFS/sys" 2>/dev/null || mount --bind /sys "$ROOTFS/sys"
    mountpoint -q "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root"
    [ -d "$SYS_MOD/opt" ] && { mountpoint -q "$ROOTFS/opt" 2>/dev/null || mount --bind "$SYS_MOD/opt" "$ROOTFS/opt"; }
    mount_ws
    ok "all mounts completed"
}

# DNS 配置
write_resolv() {
    local primary=$(awk '$2=="00000000"{print $1; exit}' /proc/net/route 2>/dev/null)
    local dns=""
    [ -n "$primary" ] && dns=$(getprop "net.$primary.dns1" 2>/dev/null)
    [ -z "$dns" ] && dns=$(getprop "net.dns1" 2>/dev/null)
    [ -z "$dns" ] && dns="223.5.5.5"
    echo "nameserver $dns" > "$ROOTFS/etc/resolv.conf"
    echo "nameserver 119.29.29.29" >> "$ROOTFS/etc/resolv.conf"
    ok "DNS configured: $dns, 119.29.29.29"
}

# 检查或准备 rootfs
if [ -x "$ROOTFS/bin/sh" ] && [ -f "$ROOTFS/etc/debian_version" -o -f "$ROOTFS/etc/os-release" ]; then
    step "rootfs exists (Debian/Ubuntu), skipping extract"
else
    step "extracting Ubuntu rootfs..."
    SRC="$TMP/ubuntu-rootfs.tar.gz"
    [ -f "$SRC" ] || die "rootfs not found at $SRC (App should pre-download)"
    
    rm -rf "$ROOTFS" 2>/dev/null
    mkdir -p "$ROOTFS" 2>/dev/null || die "cannot create $ROOTFS"
    
    # 解压 (gzip)
    tar -xzf "$SRC" -C "$ROOTFS" || die "failed to extract rootfs"
    ok "Ubuntu rootfs extracted"
fi

mount_all
write_resolv

# Ubuntu apt sources 配置
step "configuring apt sources..."
cat > "$ROOTFS/etc/apt/sources.list" <<'APTSRC'
deb http://ports.ubuntu.com/ubuntu-ports noble main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-updates main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-security main restricted universe multiverse
APTSRC

# apt update
step "updating package lists..."
crun /usr/bin/apt-get update -qq || die "apt update failed"

# 安装基础工具和 Node.js
step "installing Node.js and tools..."
crun /usr/bin/apt-get install -y --no-install-recommends ca-certificates curl gpg || die "failed to install curl+gpg"

# NodeSource Node.js 22.x setup
step "configuring NodeSource repository..."
crun /bin/bash -c 'curl -fsSL https://deb.nodesource.com/setup_22.x | bash -' || die "NodeSource setup failed"

crun /usr/bin/apt-get install -y --no-install-recommends nodejs git ripgrep fd-find || die "failed to install packages"

# fd-find 包的二进制是 fdfind，DSH 需要 fd
[ -f "$ROOTFS/usr/bin/fdfind" ] && ln -sf /usr/bin/fdfind "$ROOTFS/usr/local/bin/fd" 2>/dev/null

crun /usr/bin/node --version || die "node not working"
crun /usr/bin/npm --version || die "npm not working"
ok "Node.js $(crun /usr/bin/node --version) installed"

# 网络检查（用于诊断）
step "testing network..."
cat > "$DHOME/netcheck.js" <<'NETCK'
const https = require('https');
function check(h,p,cb) {
    const req = https.request({hostname:h,port:p,path:'/',method:'HEAD',timeout:3000},r=>cb(null,r.statusCode));
    req.on('error',cb); req.end();
}
check('api.deepseek.com',443,(e,c)=>console.log(e?'✗':'✓','api.deepseek.com:443',e||c));
check('registry.npmmirror.com',443,(e,c)=>{console.log(e?'✗':'✓','npmmirror:443',e||c);process.exit(0);});
setTimeout(()=>process.exit(1),5000);
NETCK
crun /usr/bin/node /root/netcheck.js 2>&1 | grep -q '✓' && ok "network OK" || warn "network test failed (will retry with mirror)"

# 安装 DSH
step "installing DSH..."
NPMOPTS="i -g --prefix /usr --ignore-scripts --no-audit --no-fund --loglevel=error --fetch-timeout=60000 --fetch-retries=2"

# Try npmmirror first
if crun /usr/bin/npm $NPMOPTS --registry=https://registry.npmmirror.com @deepseek-ai/dsh@0.2.2-rc.5 2>&1; then
    ok "DSH installed (npmmirror)"
elif crun /usr/bin/npm $NPMOPTS @deepseek-ai/dsh@latest 2>&1; then
    ok "DSH installed (npm official)"
else
    die "DSH installation failed"
fi

DSH_BIN="$ROOTFS/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js"
[ -f "$DSH_BIN" ] || die "DSH not found at $DSH_BIN"
ok "DSH binaries present"

# Data migration (from Termux 1.0 if exists)
OLD_DSH=/data/data/com.termux/files/home/.dsh
if [ -d "$OLD_DSH" ] && [ ! -f "$DHOME/.dsh/migrated" ]; then
    step "migrating data from Termux..."
    mkdir -p "$DHOME/.dsh" 2>/dev/null
    for f in .credentials.yaml .anonymous-user-id settings.yaml; do
        [ -f "$OLD_DSH/$f" ] && cp "$OLD_DSH/$f" "$DHOME/.dsh/" 2>/dev/null
    done
    for d in sessions storages; do
        [ -d "$OLD_DSH/$d" ] && cp -r "$OLD_DSH/$d" "$DHOME/.dsh/" 2>/dev/null
    done
    # Rename workspace directory
    if [ -d "$OLD_DSH/storages" ]; then
        find "$DHOME/.dsh/storages" -type d -name '--workspace--' 2>/dev/null | while read ws; do
            mv "$ws" "$(dirname "$ws")/--data-dsh-workspace--" 2>/dev/null
        done
    fi
    # Rewrite paths in storages
    find "$DHOME/.dsh/storages" -name '*.json' -o -name '*.yaml' 2>/dev/null | while read f; do
        sed -i 's|/data/data/com.termux/files/home/.dsh|/root/.dsh|g; s|/data/data/com.termux/files/home/workspace|/data/dsh-workspace|g' "$f" 2>/dev/null
    done
    touch "$DHOME/.dsh/migrated"
    ok "data migrated from Termux"
fi

# Default workspace.json setup
mkdir -p "$DHOME/.dsh/storages/workspace" 2>/dev/null
if [ ! -f "$DHOME/.dsh/storages/workspace/workspace.json" ]; then
    cat > "$DHOME/.dsh/storages/workspace/workspace.json" <<'WSJSON'
{"global":{"defaultWorkspaceId":"--data-dsh-workspace--"},"byId":{}}
WSJSON
    chmod 600 "$DHOME/.dsh/storages/workspace/workspace.json"
    ok "default workspace.json created"
fi

# Cordis config patch
mkdir -p "$DHOME/.dsh/profiles/web" 2>/dev/null
CCONF="$DHOME/.dsh/profiles/web/cordis.patch.yml"
if [ ! -f "$CCONF" ]; then
    cat > "$CCONF" <<'CORDIS'
packages:
  '@deepseek-ai/dsh-presets':
    filePolicy: danger-full-access
    sandboxPolicy: danger-full-access
  '@deepseek-ai/dsh-tools':
    approval:
      policy: never
    filePolicy: danger-full-access
    sandboxPolicy: danger-full-access
CORDIS
    chmod 600 "$CCONF"
    ok "cordis.patch.yml created"
fi

chown -R 0:0 "$DHOME/.dsh" 2>/dev/null
chmod 755 "$DHOME" "$DHOME/.dsh" 2>/dev/null

# ==== Host-side service scripts ====

mkdir -p "$BIN" "$RUN" 2>/dev/null

# boot.sh (host-side): mounts + starts chroot services
cat > "$BIN/boot.sh" <<'HOSTBOOT'
#!/system/bin/sh
DH=/data/local/dsh
DHOME=$DH/home
ROOTFS=$DH/rootfs
BIN=$DH/bin
RUN=$DHOME/.dsh-run
WS=/data/dsh-workspace
SYS_MOD=/data/adb/modules/dsh-system

CH=""
command -v chroot >/dev/null 2>&1 && CH="chroot"
[ -n "$CH" ] || { [ -x /data/adb/ksu/bin/busybox ] && CH="/data/adb/ksu/bin/busybox chroot"; }
[ -n "$CH" ] || { [ -x /data/adb/magisk/busybox ] && CH="/data/adb/magisk/busybox chroot"; }
[ -z "$CH" ] && { echo "no chroot"; exit 1; }

crun() { $CH "$ROOTFS" /usr/bin/env -i HOME=/root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin "$@"; }

# Mount all
mountpoint -q "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc"
mountpoint -q "$ROOTFS/dev" 2>/dev/null || mount --bind /dev "$ROOTFS/dev"
mountpoint -q "$ROOTFS/dev/shm" 2>/dev/null || mount -t tmpfs -o size=64m tmpfs "$ROOTFS/dev/shm"
mountpoint -q "$ROOTFS/sys" 2>/dev/null || mount --bind /sys "$ROOTFS/sys"
mountpoint -q "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root"
[ -d "$SYS_MOD/opt" ] && { mountpoint -q "$ROOTFS/opt" 2>/dev/null || mount --bind "$SYS_MOD/opt" "$ROOTFS/opt"; }

# Workspace mount (清自引用后挂载)
ws_link="$ROOTFS/data/dsh-workspace"
[ -L "$ws_link" ] && rm -f "$ws_link" 2>/dev/null
c=0; while mountpoint -q "$ws_link" 2>/dev/null; do umount "$ws_link" 2>/dev/null || break; c=$((c+1)); [ $c -gt 300 ] && exit 1; done
mkdir -p "$WS" "$ws_link" 2>/dev/null
mount --bind "$WS" "$ws_link" || exit 1

# DNS
primary=$(awk '$2=="00000000"{print $1; exit}' /proc/net/route 2>/dev/null)
dns=$(getprop "net.$primary.dns1" 2>/dev/null)
[ -z "$dns" ] && dns=$(getprop "net.dns1" 2>/dev/null)
[ -z "$dns" ] && dns="223.5.5.5"
echo "nameserver $dns" > "$ROOTFS/etc/resolv.conf"
echo "nameserver 119.29.29.29" >> "$ROOTFS/etc/resolv.conf"

mkdir -p "$RUN" 2>/dev/null
crun /bin/sh /root/boot.sh "$@"
HOSTBOOT

# stop.sh (host-side)
cat > "$BIN/stop.sh" <<'HOSTSTOP'
#!/system/bin/sh
RUN=/data/local/dsh/home/.dsh-run
mkdir -p "$RUN" 2>/dev/null
date +%s > "$RUN/hold"
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    case "$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)" in
        *"dsh/lib/bin.js"*|*"control.js"*|*"watchdog.sh"*) kill "${p#/proc/}" 2>/dev/null ;;
    esac
done
HOSTSTOP

# start-control.sh (host-side): generates token + starts control.js
cat > "$BIN/start-control.sh" <<'HOSTCTL'
#!/system/bin/sh
DH=/data/local/dsh
DHOME=$DH/home
ROOTFS=$DH/rootfs
RUN=$DHOME/.dsh-run
mkdir -p "$RUN" 2>/dev/null

# Kill existing control
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    case "$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)" in
        *"control.js"*) kill "${p#/proc/}" 2>/dev/null ;;
    esac
done

# Generate random 32-char token
CTOK=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
echo -n "$CTOK" > "$RUN/control.token"
chmod 600 "$RUN/control.token"
mkdir -p /data/data/com.dsh.launcher/files 2>/dev/null
echo -n "$CTOK" > /data/data/com.dsh.launcher/files/control.token 2>/dev/null
chmod 600 /data/data/com.dsh.launcher/files/control.token 2>/dev/null
echo -n "$CTOK" > /data/local/tmp/dsh-token.txt
chmod 644 /data/local/tmp/dsh-token.txt

CH=""
command -v chroot >/dev/null 2>&1 && CH="chroot"
[ -n "$CH" ] || { [ -x /data/adb/ksu/bin/busybox ] && CH="/data/adb/ksu/bin/busybox chroot"; }
[ -n "$CH" ] || exit 1

# Set oom_score_adj for control.js
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    case "$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)" in
        *"control.js"*) echo -1000 > "$p/oom_score_adj" 2>/dev/null ;;
    esac
done

setsid $CH "$ROOTFS" /usr/bin/env -i \
    HOME=/root \
    DSH_HOME=/root/.dsh \
    DSH_CTL_TOKEN=$CTOK \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8 \
    /usr/bin/node /root/control.js >> "$RUN/control.log" 2>&1 < /dev/null &
echo $! > "$RUN/control.pid"
chmod 666 "$RUN/control.log" "$RUN/control.pid" 2>/dev/null
echo "CONTROL_STARTED"
HOSTCTL

# watchdog.sh
cat > "$BIN/watchdog.sh" <<'HOSTDOG'
#!/system/bin/sh
DH=/data/local/dsh
DHOME=$DH/home
RUN=$DHOME/.dsh-run
BIN=$DH/bin
mkdir -p "$RUN" 2>/dev/null

alive() {
    if [ -x /system/bin/nc ]; then
        echo -n '' | /system/bin/nc -w 3 127.0.0.1 "$1" >/dev/null 2>&1 && return 0
    fi
    netstat -tln 2>/dev/null | grep 'LISTEN' | grep -q ":$1 " && return 0
    return 1
}

api_ok() {
    CH=""
    command -v chroot >/dev/null 2>&1 && CH="chroot"
    [ -n "$CH" ] || { [ -x /data/adb/ksu/bin/busybox ] && CH="/data/adb/ksu/bin/busybox chroot"; }
    [ -n "$CH" ] || return 0
    $CH "$DH/rootfs" /usr/bin/node -e "fetch('http://127.0.0.1:63615/api').then(r=>process.exit(r.status===404?1:0)).catch(()=>process.exit(1))" >/dev/null 2>&1
}

while :; do
    sleep 30
    if [ -f "$RUN/hold" ]; then
        NOW=$(date +%s 2>/dev/null || echo 0)
        HOLD=$(cat "$RUN/hold" 2>/dev/null || echo 0)
        if [ "$NOW" -gt 0 ] 2>/dev/null && [ "$HOLD" -gt 0 ] 2>/dev/null; then
            [ $((NOW - HOLD)) -lt 300 ] && continue
        else
            continue
        fi
        rm -f "$RUN/hold" 2>/dev/null
    fi
    tail -c 8000 "$RUN/web.log" > /data/local/tmp/dsh-web.log 2>/dev/null
    chmod 666 /data/local/tmp/dsh-web.log 2>/dev/null
    if ! alive 63615 || ! api_ok; then
        echo "[$(date)] web down, restarting" >> "$RUN/watchdog.log" 2>&1
        sh "$BIN/boot.sh" >> "$RUN/watchdog.log" 2>&1
    fi
    if ! alive 63616; then
        echo "[$(date)] control down, restarting" >> "$RUN/watchdog.log" 2>&1
        sh "$BIN/start-control.sh" >> "$RUN/watchdog.log" 2>&1
    fi
done
HOSTDOG

# start-watchdog.sh
cat > "$BIN/start-watchdog.sh" <<'HOSTDOGSTART'
#!/system/bin/sh
BIN=/data/local/dsh/bin
running=0
for c in /proc/[0-9]*/cmdline; do
    [ -r "$c" ] || continue
    case "$(tr '\0' ' ' < "$c" 2>/dev/null)" in
        *"bin/watchdog.sh "*) running=1; break ;;
    esac
done
if [ "$running" = "1" ]; then
    exit 0
fi
setsid sh "$BIN/watchdog.sh" >/dev/null 2>&1 < /dev/null &
echo "WATCHDOG_STARTED"
HOSTDOGSTART

chmod 755 "$BIN/boot.sh" "$BIN/stop.sh" "$BIN/start-control.sh" "$BIN/watchdog.sh" "$BIN/start-watchdog.sh"

# ==== Chroot-inner scripts ====

# boot.sh (chroot-inner): launches DSH web + control.js
cat > "$DHOME/boot.sh" <<'INBOOT'
#!/bin/sh
export HOME=/root
export DSH_HOME=/root/.dsh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
PORT=${1:-63615}
HOST=${2:-127.0.0.1}
RUN=/root/.dsh-run
LOG=$RUN/web.log
PIDF=$RUN/web.pid
DJS=/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js

mkdir -p "$RUN" /data/dsh-workspace "$HOME/.dsh-bin"
if [ -x /opt/dsh-system/bin/dsh-sys-client ]; then
    ln -sf /opt/dsh-system/bin/dsh-sys-client "$HOME/.dsh-bin/dsh-sys" 2>/dev/null
fi
export PATH="$HOME/.dsh-bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Kill old web process
if [ -f "$PIDF" ]; then
    OLD=$(cat "$PIDF" 2>/dev/null)
    [ -n "$OLD" ] && kill "$OLD" 2>/dev/null
fi
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'dsh/lib/bin.js'; then
        kill "${p#/proc/}" 2>/dev/null
    fi
done
sleep 1

[ -f "$LOG" ] || : > "$LOG"
echo "=== boot $(date) ===" >> "$LOG"
cd /data/dsh-workspace || exit 1
LAUNCH=setsid
command -v setsid >/dev/null 2>&1 || LAUNCH=

# Launch DSH (no --expose-internals, no --require netguard with glibc)
$LAUNCH /bin/sh -c "/usr/bin/node --max-old-space-size=768 '$DJS' --profile web --host '$HOST' --port '$PORT' --no-open; echo \"[WEBEXIT] \$(date +%H:%M:%S) code=\$?\" >> '$LOG'; tail -c 8000 '$LOG' > /data/local/tmp/dsh-web.log 2>/dev/null; chmod 666 /data/local/tmp/dsh-web.log 2>/dev/null" >> "$LOG" 2>&1 < /dev/null &
echo $! > "$PIDF"

# OOM protection
sleep 1
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'dsh/lib/bin.js' && echo -1000 > "$p/oom_score_adj" 2>/dev/null
done

# Start control.js if not running
if ! /usr/bin/node -e "const n=require('net');const s=n.connect(63616,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
    if [ -f /root/control.js ]; then
        $LAUNCH /usr/bin/node /root/control.js >> "$RUN/control.log" 2>&1 < /dev/null &
    fi
fi
sleep 1
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'control\.js' && echo -1000 > "$p/oom_score_adj" 2>/dev/null
done

chmod 666 "$LOG" "$PIDF" 2>/dev/null

# Wait for web to be ready (60x1s)
i=0
while [ $i -lt 60 ]; do
    if /usr/bin/node -e "const n=require('net');const s=n.connect($PORT,'$HOST');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
        api_ok() {
            /usr/bin/node -e "fetch('http://127.0.0.1:$PORT/api').then(r=>process.exit(r.status===404?1:0)).catch(()=>process.exit(1))" 2>/dev/null
        }
        api_ok
        A=$?
        if [ $A -eq 0 ]; then
            echo "READY"
            exit 0
        else
            echo "API not mounted (got 404), restarting..." >&2
            for p in /proc/[0-9]*; do
                [ -r "$p/cmdline" ] || continue
                tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'dsh/lib/bin.js' && kill "${p#/proc/}" 2>/dev/null
            done
            exec "$0" "$@"
        fi
    fi
    sleep 1
    i=$((i+1))
done
echo "TIMEOUT" >&2
exit 1
INBOOT

# stop.sh (chroot-inner)
cat > "$DHOME/stop.sh" <<'INSTOP'
#!/bin/sh
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    case "$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)" in
        *"dsh/lib/bin.js"*|*"control.js"*) kill "${p#/proc/}" 2>/dev/null ;;
    esac
done
INSTOP

chmod 755 "$DHOME/boot.sh" "$DHOME/stop.sh"

# ==== control.js (Node.js HTTP service on 63616) ====

cat > "$DHOME/control.js" <<'CONTROLJS'
// Control service: Android app → 63616 → chroot commands
const http = require('http');
const { execFile } = require('child_process');
const fs = require('fs');
const path = require('path');

const TOKEN = process.env.DSH_CTL_TOKEN || '';
if (!TOKEN) { console.error('no DSH_CTL_TOKEN'); process.exit(1); }

const HOME = '/root';
const RUN = `${HOME}/.dsh-run`;
const BIN = '/data/local/dsh/bin';

function auth(req,res){
    const t = req.headers['x-dsh-token'];
    if(t!==TOKEN){res.writeHead(401);res.end('unauthorized');return false;}
    return true;
}

let restarting = false;
let lastRestart = 0;

function supervise(){
    if(restarting)return;
    const now = Date.now();
    if(now - lastRestart < 45000)return;
    
    const nc = '/system/bin/nc';
    if(!fs.existsSync(nc)){
        execFile('/usr/bin/node',['-e',"const n=require('net');const s=n.connect(63615,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));"],{},(e)=>{
            if(e){
                console.log('[supervise] web down, restarting...');
                restarting=true;
                lastRestart=Date.now();
                execFile('/bin/sh',[`${HOME}/boot.sh`],{env:{HOME,PATH:'/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'}},()=>{
                    setTimeout(()=>restarting=false,45000);
                });
            }
        });
        return;
    }
    
    execFile(nc,['-w','3','127.0.0.1','63615'],{},(e)=>{
        if(e){
            console.log('[supervise] web down (nc failed), restarting...');
            restarting=true;
            lastRestart=Date.now();
            execFile('/bin/sh',[`${HOME}/boot.sh`],{env:{HOME,PATH:'/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'}},()=>{
                setTimeout(()=>restarting=false,45000);
            });
        }
    });
}

setInterval(supervise, 20000);

const server = http.createServer((req,res)=>{
    const u = req.url || '/';
    if(u==='/status'){
        if(!auth(req,res))return;
        res.writeHead(200,{'Content-Type':'text/plain'});
        res.end('OK');
        return;
    }
    if(u==='/start'){
        if(!auth(req,res))return;
        res.writeHead(200,{'Content-Type':'text/plain'});
        res.end('starting');
        setTimeout(()=>{
            execFile('/bin/sh',[`${HOME}/boot.sh`],{env:{HOME,PATH:'/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'}});
        },100);
        return;
    }
    if(u==='/stop'){
        if(!auth(req,res))return;
        res.writeHead(200,{'Content-Type':'text/plain'});
        res.end('stopping');
        fs.writeFileSync(`${RUN}/hold`,String(Math.floor(Date.now()/1000)));
        setTimeout(()=>{
            execFile('/bin/sh',[`${HOME}/stop.sh`],{env:{HOME,PATH:'/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'}});
        },100);
        return;
    }
    if(u==='/url'){
        if(!auth(req,res))return;
        try{
            const t = fs.readFileSync(`${RUN}/.auth-token`,'utf8').trim();
            const url = `http://127.0.0.1:63615/?token=${encodeURIComponent(t)}`;
            res.writeHead(200,{'Content-Type':'text/plain'});
            res.end(url);
        }catch(e){
            res.writeHead(500);
            res.end('token not found');
        }
        return;
    }
    if(u==='/log'){
        if(!auth(req,res))return;
        try{
            const log = fs.readFileSync(`${RUN}/web.log`,'utf8');
            const tail = log.slice(-8000);
            res.writeHead(200,{'Content-Type':'text/plain; charset=utf-8'});
            res.end(tail);
        }catch(e){
            res.writeHead(500);
            res.end('log not found');
        }
        return;
    }
    if(u.startsWith('/sh?f=')){
        if(!auth(req,res))return;
        const f = decodeURIComponent(u.slice(6));
        if(!f.startsWith('/data/local/tmp/')){
            res.writeHead(400);
            res.end('only /data/local/tmp allowed');
            return;
        }
        res.writeHead(200,{'Content-Type':'text/plain'});
        res.end('executing');
        setTimeout(()=>{
            execFile('/bin/sh',['-c',`sh ${f}`],{timeout:90000,env:{HOME,PATH:'/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'}},(e,o,er)=>{
                console.log('[sh]',f,e?'err:'+e:'ok',o||er||'');
            });
        },100);
        return;
    }
    res.writeHead(404);
    res.end('not found');
});

server.on('error',(e)=>console.error('[control]',e));
server.listen(63616,'127.0.0.1',()=>console.log('[control] listening on 63616'));
CONTROLJS

chmod 644 "$DHOME/control.js"

# ==== Finish ====

ok "installation complete"
sh "$BIN/start-control.sh" || die "control service start failed"
sh "$BIN/start-watchdog.sh" || warn "watchdog start failed (non-fatal)"

echo "__DSH_DONE__ 0"
exit 0