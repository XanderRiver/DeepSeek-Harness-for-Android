#!/system/bin/sh
# dsh-skip-sensitive: chroot 内部路径（/root /usr/bin 等），非本机文件系统路径
# DSH Android 安装器 v2 —— Alpine chroot，不依赖 Termux
# 由安装器 APK 以 root 身份执行；幂等，可重复运行

DH=/data/local/dsh
ROOTFS=$DH/rootfs
DHOME=$DH/home
BIN=$DH/bin
RUN=$DHOME/.dsh-run
WS=/data/dsh-workspace
TMP=/data/local/tmp
SYS_MOD=/data/adb/modules/dsh-system

ALPINE_VER=3.21
ALPINE_REL=3.21.3
TARBALL=alpine-minirootfs-$ALPINE_REL-aarch64.tar.gz

step() { echo "STEP: $*"; }
ok()   { echo "OK: $*"; }
warn() { echo "WARN: $*"; }
die()  { echo "FAIL: $*"; exit 1; }

step "检查运行环境"
[ "$(id -u)" = "0" ] || die "必须以 root 运行"
ABI=$(getprop ro.product.cpu.abi 2>/dev/null)
case "$ABI" in
    arm64*) ok "架构 $ABI" ;;
    *) die "只支持 arm64 设备（当前 $ABI）" ;;
esac

CHROOT=""
if command -v chroot >/dev/null 2>&1; then
    CHROOT="chroot"
elif [ -x /data/adb/ksu/bin/busybox ]; then
    CHROOT="/data/adb/ksu/bin/busybox chroot"
elif [ -x /system/xbin/busybox ]; then
    CHROOT="/system/xbin/busybox chroot"
fi
[ -n "$CHROOT" ] || die "系统缺少 chroot 命令"
ok "chroot 可用（$CHROOT）"

step "准备目录"
mkdir -p "$DH" "$DHOME" "$BIN" "$RUN" "$WS" "$ROOTFS"
chmod 755 "$DH" "$DHOME" "$BIN" "$RUN" "$WS"
chmod 755 /data/local 2>/dev/null

# ---------- 挂载 ----------
mount_all() {
    mkdir -p "$ROOTFS/proc" "$ROOTFS/dev" "$ROOTFS/sys" "$ROOTFS/root" "$ROOTFS/workspace" "$ROOTFS/tmp" "$ROOTFS/opt"

    # 装了 dsh-system 模块时，把模块目录挂进 chroot，DSH 里就能用 dsh-sys
    if [ -d "$SYS_MOD" ]; then
        mkdir -p "$ROOTFS/opt/dsh-system"
        if ! mountpoint -q "$ROOTFS/opt/dsh-system" 2>/dev/null; then
            mount --bind "$SYS_MOD" "$ROOTFS/opt/dsh-system" 2>/dev/null
        fi
    fi

    if ! mountpoint -q "$ROOTFS/proc" 2>/dev/null; then
        mount --bind /proc "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc" 2>/dev/null
    fi
    if ! mountpoint -q "$ROOTFS/dev" 2>/dev/null; then
        mount --bind /dev "$ROOTFS/dev" 2>/dev/null
    fi
    if ! mountpoint -q "$ROOTFS/sys" 2>/dev/null; then
        mount --bind /sys "$ROOTFS/sys" 2>/dev/null
    fi
    if ! mountpoint -q "$ROOTFS/root" 2>/dev/null; then
        mount --bind "$DHOME" "$ROOTFS/root" 2>/dev/null
    fi
    if ! mountpoint -q "$ROOTFS/workspace" 2>/dev/null; then
        mount --bind "$WS" "$ROOTFS/workspace" 2>/dev/null
    fi
    chmod 1777 "$ROOTFS/tmp" 2>/dev/null

    if [ -d "$ROOTFS/proc/1" ]; then
        ok "挂载就绪"
    else
        warn "proc 挂载失败（SELinux 可能拦截），继续尝试安装"
    fi
}

# ---------- DNS ----------
write_resolv() {
    mkdir -p "$ROOTFS/etc"
    DNS=""
    D1=$(getprop net.dns1 2>/dev/null)
    D2=$(getprop net.dns2 2>/dev/null)
    [ -n "$D1" ] && case "$D1" in *.*.*.*) DNS="$DNS $D1" ;; esac
    [ -n "$D2" ] && case "$D2" in *.*.*.*) DNS="$DNS $D2" ;; esac
    if [ -z "$DNS" ]; then
        DNS=$(dumpsys connectivity 2>/dev/null | grep -o 'DnsAddresses: \[[^]]*' | head -1 \
              | grep -o '[0-9]\{1,3\}\(\.[0-9]\{1,3\}\)\{3\}' | head -3)
    fi
    [ -z "$DNS" ] && DNS="223.5.5.5 119.29.29.29"
    : > "$ROOTFS/etc/resolv.conf"
    for d in $DNS; do
        echo "nameserver $d" >> "$ROOTFS/etc/resolv.conf"
    done
    ok "DNS:$DNS"
}

# ---------- rootfs ----------
step "安装 Alpine rootfs"
if [ -x "$ROOTFS/bin/sh" ] && [ -f "$ROOTFS/etc/alpine-release" ]; then
    ok "rootfs 已存在（$(cat "$ROOTFS/etc/alpine-release" 2>/dev/null)），跳过下载"
else
    M1="https://dl-cdn.alpinelinux.org/alpine/v$ALPINE_VER/releases/aarch64/$TARBALL"
    M2="https://mirrors.tuna.tsinghua.edu.cn/alpine/v$ALPINE_VER/releases/aarch64/$TARBALL"
    M3="https://mirrors.aliyun.com/alpine/v$ALPINE_VER/releases/aarch64/$TARBALL"
    rm -f "$TMP/$TARBALL"
    GOT=""
    for u in "$M1" "$M2" "$M3"; do
        echo "  - 尝试 $(echo "$u" | cut -d/ -f3)"
        if curl -4 -sL --retry 2 --connect-timeout 20 --max-time 600 -o "$TMP/$TARBALL" "$u"; then
            if [ -s "$TMP/$TARBALL" ] && [ "$(wc -c < "$TMP/$TARBALL")" -gt 2000000 ]; then
                GOT="$u"
                break
            fi
        fi
    done
    [ -n "$GOT" ] || die "rootfs 下载失败，检查网络"
    ok "已下载 $(wc -c < "$TMP/$TARBALL") 字节"

    rm -rf "$ROOTFS"
    mkdir -p "$ROOTFS"
    gzip -dc "$TMP/$TARBALL" | tar xf - -C "$ROOTFS" 2>/dev/null
    [ -x "$ROOTFS/bin/sh" ] || die "rootfs 解包失败"
    rm -f "$TMP/$TARBALL"
    ok "rootfs 就位"
fi

mount_all
write_resolv

step "配置软件源"
cat > "$ROOTFS/etc/apk/repositories" <<REPOEOF
https://mirrors.tuna.tsinghua.edu.cn/alpine/v$ALPINE_VER/main
https://mirrors.tuna.tsinghua.edu.cn/alpine/v$ALPINE_VER/community
REPOEOF
if ! $CHROOT "$ROOTFS" /sbin/apk update >/dev/null 2>&1; then
    warn "镜像源更新失败，回退官方源"
    cat > "$ROOTFS/etc/apk/repositories" <<REPOEOF
https://dl-cdn.alpinelinux.org/alpine/v$ALPINE_VER/main
https://dl-cdn.alpinelinux.org/alpine/v$ALPINE_VER/community
REPOEOF
fi
ok "软件源已配置"

step "安装 Node.js 与基础工具"
if $CHROOT "$ROOTFS" /usr/bin/node -v >/dev/null 2>&1; then
    ok "node 已安装（$($CHROOT "$ROOTFS" /usr/bin/node -v 2>/dev/null)）"
else
    echo "  - apk add nodejs npm git ripgrep（约 30 MB）"
    $CHROOT "$ROOTFS" /sbin/apk add --no-cache nodejs npm git ripgrep >/dev/null 2>&1
fi
$CHROOT "$ROOTFS" /usr/bin/node -v >/dev/null 2>&1 || {
    warn "node 启动失败，重试一次"
    $CHROOT "$ROOTFS" /sbin/apk add --no-cache --force-broken-world nodejs >/dev/null 2>&1
}
NODE_V=$($CHROOT "$ROOTFS" /usr/bin/node -v 2>&1)
[ -n "$NODE_V" ] || die "node 无法运行：$NODE_V"
ok "node $NODE_V"

NPM_V=$($CHROOT "$ROOTFS" /usr/bin/npm -v 2>&1)
[ -n "$NPM_V" ] || die "npm 无法运行"
ok "npm $NPM_V"

step "安装 DSH"
DSH_BIN=/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js
if $CHROOT "$ROOTFS" /bin/sh -c "test -f $DSH_BIN"; then
    ok "DSH 已存在"
else
    echo "  - npm install（可能耗时数分钟）"
    $CHROOT "$ROOTFS" /bin/sh -c \
        "cd /root && HOME=/root npm i -g --ignore-scripts --no-audit --no-fund @deepseek-ai/dsh 2>&1 | tail -3"
    $CHROOT "$ROOTFS" /bin/sh -c "test -f $DSH_BIN" || die "DSH 安装失败"
fi
ok "DSH 已就位"

step "迁移 1.0 数据"
OLD_DSH=/data/data/com.termux/files/home/.dsh
if [ ! -d "$OLD_DSH" ]; then
    ok "未发现 Termux 版数据，跳过"
elif [ -d "$DHOME/.dsh/sessions" ] || [ -f "$DHOME/.dsh/.credentials.yaml" ]; then
    ok "2.0 已有数据，跳过迁移"
else
    mkdir -p "$DHOME/.dsh"
    for f in .credentials.yaml .anonymous-user-id settings.yaml; do
        if [ -f "$OLD_DSH/$f" ]; then
            cp -f "$OLD_DSH/$f" "$DHOME/.dsh/$f" && ok "迁移 $f"
        fi
    done
    for d in sessions storages; do
        if [ -d "$OLD_DSH/$d" ]; then
            cp -a "$OLD_DSH/$d" "$DHOME/.dsh/$d" && ok "迁移 $d"
        fi
    done
    if [ -d "$DHOME/.dsh/sessions/--data-dsh-workspace--" ] && [ ! -d "$DHOME/.dsh/sessions/--workspace--" ]; then
        mv "$DHOME/.dsh/sessions/--data-dsh-workspace--" "$DHOME/.dsh/sessions/--workspace--"
        ok "会话目录重映射 --data-dsh-workspace-- -> --workspace--"
    fi
    find "$DHOME/.dsh/storages" -name '*.json' -type f 2>/dev/null | while read -r jf; do
        sed -i 's#/data/dsh-workspace#/workspace#g; s#/data/data/com.termux/files/home#/root#g' "$jf"
    done
    if [ -d "$OLD_DSH/plugins" ]; then
        cp -a "$OLD_DSH/plugins" "$DHOME/.dsh/plugins" 2>/dev/null \
            && warn "插件源码已复制到 ~/.dsh/plugins：2.0 用 Alpine 版 Node，原生模块 ABI 不同，需在设置里重装插件"
    fi
    ok "1.0 数据迁移完成（会话 / 登录态 / 工作区路径已改写）"
fi

step "写入服务脚本"
# 宿主机侧：挂载 + 进入 chroot 执行
cat > "$BIN/boot.sh" <<'HOSTBOOT'
#!/system/bin/sh
DH=/data/local/dsh
ROOTFS=$DH/rootfs
DHOME=$DH/home
WS=/data/dsh-workspace

CHROOT=""
if command -v chroot >/dev/null 2>&1; then CHROOT="chroot"
elif [ -x /data/adb/ksu/bin/busybox ]; then CHROOT="/data/adb/ksu/bin/busybox chroot"
elif [ -x /system/xbin/busybox ]; then CHROOT="/system/xbin/busybox chroot"
fi
[ -n "$CHROOT" ] || { echo "no chroot"; exit 1; }

mkdir -p "$ROOTFS/proc" "$ROOTFS/dev" "$ROOTFS/sys" "$ROOTFS/root" "$ROOTFS/workspace" "$ROOTFS/opt"
mountpoint -q "$ROOTFS/proc" 2>/dev/null || { mount --bind /proc "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc" 2>/dev/null; }
mountpoint -q "$ROOTFS/dev"  2>/dev/null || mount --bind /dev "$ROOTFS/dev" 2>/dev/null
mountpoint -q "$ROOTFS/sys"  2>/dev/null || mount --bind /sys "$ROOTFS/sys" 2>/dev/null
mountpoint -q "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root" 2>/dev/null
mountpoint -q "$ROOTFS/workspace" 2>/dev/null || mount --bind "$WS" "$ROOTFS/workspace" 2>/dev/null
if [ -d /data/adb/modules/dsh-system ]; then
    mkdir -p "$ROOTFS/opt/dsh-system"
    mountpoint -q "$ROOTFS/opt/dsh-system" 2>/dev/null || mount --bind /data/adb/modules/dsh-system "$ROOTFS/opt/dsh-system" 2>/dev/null
fi

DNS=""
D1=$(getprop net.dns1 2>/dev/null); D2=$(getprop net.dns2 2>/dev/null)
[ -n "$D1" ] && case "$D1" in *.*.*.*) DNS="$DNS $D1" ;; esac
[ -n "$D2" ] && case "$D2" in *.*.*.*) DNS="$DNS $D2" ;; esac
[ -z "$DNS" ] && DNS="223.5.5.5 119.29.29.29"
: > "$ROOTFS/etc/resolv.conf"
for d in $DNS; do echo "nameserver $d" >> "$ROOTFS/etc/resolv.conf"; done

exec $CHROOT "$ROOTFS" /bin/sh /root/boot.sh "$@"
HOSTBOOT

cat > "$BIN/stop.sh" <<'HOSTSTOP'
#!/system/bin/sh
DH=/data/local/dsh
ROOTFS=$DH/rootfs
CHROOT=""
if command -v chroot >/dev/null 2>&1; then CHROOT="chroot"
elif [ -x /data/adb/ksu/bin/busybox ]; then CHROOT="/data/adb/ksu/bin/busybox chroot"
elif [ -x /system/xbin/busybox ]; then CHROOT="/system/xbin/busybox chroot"
fi
[ -n "$CHROOT" ] || exit 1
$CHROOT "$ROOTFS" /bin/sh /root/stop.sh
HOSTSTOP

cat > "$BIN/start-control.sh" <<'HOSTCTL'
#!/system/bin/sh
DH=/data/local/dsh
ROOTFS=$DH/rootfs
DHOME=$DH/home
RUN=$DHOME/.dsh-run
CHROOT=""
if command -v chroot >/dev/null 2>&1; then CHROOT="chroot"
elif [ -x /data/adb/ksu/bin/busybox ]; then CHROOT="/data/adb/ksu/bin/busybox chroot"
elif [ -x /system/xbin/busybox ]; then CHROOT="/system/xbin/busybox chroot"
fi
[ -n "$CHROOT" ] || exit 1

mkdir -p "$RUN" "$ROOTFS/proc" "$ROOTFS/dev" "$ROOTFS/root"
mountpoint -q "$ROOTFS/proc" 2>/dev/null || { mount --bind /proc "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc" 2>/dev/null; }
mountpoint -q "$ROOTFS/dev"  2>/dev/null || mount --bind /dev "$ROOTFS/dev" 2>/dev/null
mountpoint -q "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root" 2>/dev/null

for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'control.js'; then
        kill "${p#/proc/}" 2>/dev/null
    fi
done
sleep 1

setsid $CHROOT "$ROOTFS" /usr/bin/node /root/control.js >> "$RUN/control.log" 2>&1 < /dev/null &
echo $! > "$RUN/control.pid"
chmod 666 "$RUN/control.log" "$RUN/control.pid" 2>/dev/null
echo "CONTROL_STARTED"
HOSTCTL

chmod 755 "$BIN/boot.sh" "$BIN/stop.sh" "$BIN/start-control.sh"

# chroot 内：启动 / 停止
cat > "$DHOME/boot.sh" <<'INBOOT'
#!/bin/sh
PORT=${1:-63615}
HOST=${2:-127.0.0.1}
RUN=/root/.dsh-run
LOG=$RUN/web.log
PIDF=$RUN/web.pid
DJS=/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js

mkdir -p "$RUN" /workspace "$HOME/.dsh-bin"
if [ -x /opt/dsh-system/bin/dsh-sys-client ]; then
    ln -sf /opt/dsh-system/bin/dsh-sys-client "$HOME/.dsh-bin/dsh-sys" 2>/dev/null
fi
export PATH="$HOME/.dsh-bin:$PATH"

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

: > "$LOG"
cd /workspace || exit 1
LAUNCH=setsid
command -v setsid >/dev/null 2>&1 || LAUNCH=
$LAUNCH /usr/bin/node "$DJS" --profile web --host "$HOST" --port "$PORT" --no-open >> "$LOG" 2>&1 < /dev/null &
echo $! > "$PIDF"

# 控制服务（启动器唯一通道 63616）：不在线就顺手拉起。
# 已经在跑时绝不能重启它——从控制服务发起的 /start 会把正在处理请求的自己杀掉。
if ! /usr/bin/node -e "const n=require('net');const s=n.connect(63616,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
    if [ -f /root/control.js ]; then
        $LAUNCH /usr/bin/node /root/control.js >> "$RUN/control.log" 2>&1 < /dev/null &
    fi
fi

chmod 666 "$LOG" "$PIDF" 2>/dev/null

i=0
while [ $i -lt 60 ]; do
    if /usr/bin/node -e "const n=require('net');const s=n.connect($PORT,'$HOST');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
        echo "READY"
        grep -o 'http://[^ ]*' "$LOG" | tail -1
        exit 0
    fi
    i=$((i + 1))
    sleep 1
done
echo "TIMEOUT"
tail -25 "$LOG"
exit 1
INBOOT

cat > "$DHOME/stop.sh" <<'INSTOP'
#!/bin/sh
PIDF=/root/.dsh-run/web.pid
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
rm -f "$PIDF"
echo "STOPPED"
INSTOP

chmod 755 "$DHOME/boot.sh" "$DHOME/stop.sh"

step "写入控制服务"
cat > "$DHOME/control.js" <<'CTLEOF'
const http = require('http');
const { execFile } = require('child_process');
const fs = require('fs');
const net = require('net');

const PORT = 63616;
const WEB_PORT = 63615;
const RUN = '/root/.dsh-run';
const LOG = RUN + '/web.log';
const BOOT = '/root/boot.sh';
const STOP = '/root/stop.sh';

function readUrl() {
  try {
    const txt = fs.readFileSync(LOG, 'utf8');
    const m = txt.match(/http:\/\/[^\s"']+/g);
    return m ? m[m.length - 1] : '';
  } catch (e) { return ''; }
}

function run(script, args, cb) {
  execFile('/bin/sh', [script].concat(args || []), { timeout: 180000 }, (err, stdout, stderr) => {
    cb(err, (stdout || '') + (stderr || ''));
  });
}

function portOpen(port, cb) {
  const s = net.connect(port, '127.0.0.1');
  let done = false;
  const fin = (v) => { if (!done) { done = true; try { s.destroy(); } catch (e) {} cb(v); } };
  s.setTimeout(1500);
  s.on('connect', () => fin(true));
  s.on('timeout', () => fin(false));
  s.on('error', () => fin(false));
}

const server = http.createServer((req, res) => {
  const path = (req.url || '').split('?')[0];
  const send = (code, obj) => {
    const body = JSON.stringify(obj);
    res.writeHead(code, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) });
    res.end(body);
  };
  if (path === '/ping') return send(200, { pong: true, pid: process.pid });
  if (path === '/url') return send(200, { url: readUrl() });
  if (path === '/status') {
    return portOpen(WEB_PORT, (up) => send(200, { running: up, port: WEB_PORT, url: up ? readUrl() : '' }));
  }
  if (path === '/start') {
    return run(BOOT, [], (err, out) => send(200, { ok: !err, output: out.slice(-4000), url: readUrl() }));
  }
  if (path === '/stop') {
    return run(STOP, [], (err, out) => send(200, { ok: !err, output: out.slice(-2000) }));
  }
  send(404, { error: 'not found' });
});

server.listen(PORT, '127.0.0.1', () => console.log('control listening on ' + PORT));
CTLEOF
ok "控制服务已写入"

step "生成 profile 与完整权限 patch"
$CHROOT "$ROOTFS" /bin/sh -c \
    "mkdir -p /root/.dsh/profiles/web && cd /workspace && HOME=/root DSH_HOME=/root/.dsh DSH_PERMISSION_MODE=danger-full-access /usr/bin/node /usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js --profile web --dump-config </dev/null >/dev/null 2>&1"

mkdir -p "$DHOME/.dsh/profiles/web"
cat > "$DHOME/.dsh/profiles/web/cordis.patch.yml" <<'PATCHEOF'
- id: sandbox-policy
  config:
    mode: danger-full-access
    workspaceRoot: !!js process.cwd()
- id: approval
  config:
    policy: never
PATCHEOF
ok "已硬编码 danger-full-access + approval never"

step "预置工作区"
mkdir -p "$DHOME/.dsh/storages"
$CHROOT "$ROOTFS" /usr/bin/node -e '
const fs = require("fs"), crypto = require("crypto");
const f = process.argv[1], p = process.argv[2];
let j = { unit: { name: "workspace", version: 2 },
          global: { initialized: true, workspaceIds: [], archivedSessionIds: [], pinnedSessionIds: [] },
          tables: { workspaces: {} } };
try { j = JSON.parse(fs.readFileSync(f, "utf8")); } catch (e) {}
j.global = j.global || {};
j.global.workspaceIds = j.global.workspaceIds || [];
j.tables = j.tables || {};
j.tables.workspaces = j.tables.workspaces || {};
const hit = Object.values(j.tables.workspaces).some(function (w) { return w && w.path === p; });
if (hit) {
  console.log("EXISTS");
} else {
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  const parts = p.split("/").filter(Boolean);
  j.tables.workspaces[id] = { path: p, title: parts[parts.length - 1] || p,
                              sessionIds: [], createdAt: now, updatedAt: now };
  j.global.workspaceIds.push(id);
  fs.writeFileSync(f, JSON.stringify(j, null, 2));
  console.log("SEEDED");
}
' /root/.dsh/storages/workspace.json /workspace </dev/null
ok "工作区 /workspace 已登记"

step "写入开机自启"
mkdir -p /data/adb/service.d
cat > /data/adb/service.d/50-dsh.sh <<ATSEOF
#!/system/bin/sh
sleep 25
sh $BIN/start-control.sh
sh $BIN/boot.sh
ATSEOF
chmod 755 /data/adb/service.d/50-dsh.sh
rm -f /data/adb/service.d/99-dsh-web.sh
ok "自启已写入"

step "启动服务"
sh "$BIN/start-control.sh"
sh "$BIN/boot.sh" 2>&1 | tail -6

step "校验"
if $CHROOT "$ROOTFS" /usr/bin/node -e "const n=require('net');const s=n.connect(63615,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
    ok "DSH web 正在监听 63615"
else
    warn "DSH web 未监听，请查看 $RUN/web.log"
fi

chmod 666 "$RUN"/* 2>/dev/null
echo "DONE"
