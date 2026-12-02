#!/system/bin/sh
# DSH Android 安装器 —— 由安装器 APK 以 root 身份执行
# 幂等：重复运行会覆盖配置，不会破坏已装组件

T=/data/data/com.termux/files/usr
TU=/data/data/com.termux/files
export PREFIX=$T
export HOME=$TU/home
export PATH=$T/bin:/system/bin:/system/xbin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp
export DSH_HOME=$HOME/.dsh
export DSH_PERMISSION_MODE=danger-full-access
export LANG=en_US.UTF-8
export TERM=xterm-256color
export DEBIAN_FRONTEND=noninteractive
export CI=1
export npm_config_yes=true
export npm_config_fund=false
export npm_config_audit=false

IDX=/data/local/tmp/Packages.new
DEBS=/data/local/tmp/debs
BASE=https://packages-cf.termux.dev/apt/termux-main
RUN=$HOME/.dsh-run
WS=/data/dsh-workspace

step() { echo "STEP: $*"; }
ok()   { echo "OK: $*"; }
warn() { echo "WARN: $*"; }
die()  { echo "FAIL: $*"; exit 1; }

step "检查运行环境"
[ "$(id -u)" = "0" ] || die "必须以 root 运行"
[ -d "$TU" ] || die "未找到 Termux（$TU）"
[ -x "$T/bin/bash" ] || die "Termux 未完成初始化，请先打开一次 Termux"
TUID=$(stat -c %u "$TU" 2>/dev/null)
TGID=$(stat -c %g "$TU" 2>/dev/null)
[ -n "$TUID" ] || die "无法读取 Termux uid"
ok "Termux uid=$TUID gid=$TGID"

step "准备目录"
mkdir -p "$DEBS" "$RUN" "$WS" "$DSH_HOME/profiles/web" "$T/tmp"
chmod 755 "$RUN"

step "下载 Termux 软件源索引"
if [ ! -s "$IDX" ] || [ "$(wc -c < "$IDX")" -lt 100000 ]; then
    rm -f "$IDX"
    curl -4 -sL --retry 3 --connect-timeout 20 -o "$IDX" \
        "$BASE/dists/stable/main/binary-aarch64/Packages" || die "索引下载失败，检查网络"
fi
[ -s "$IDX" ] || die "索引为空"
ok "索引 $(wc -c < "$IDX") 字节"

pkg_file() {
    awk -v p="$1" '
        /^Package: / { cur = $2 }
        cur == p && /^Filename: / { print $2; exit }
    ' "$IDX"
}

pkg_ver() {
    awk -v p="$1" '
        /^Package: / { cur = $2 }
        cur == p && /^Version: / { print $2; exit }
    ' "$IDX"
}

inst_ver() {
    dpkg-query -W -f='${Version}' "$1" 2>/dev/null
}

# install_pkg <name> [force]
# 已装且索引版本不更高 -> 跳过；索引版本更新 -> 升级；force -> 强制重装
install_pkg() {
    name=$1
    force=$2
    cur=$(inst_ver "$name")
    avail=$(pkg_ver "$name")
    if [ -n "$cur" ] && [ -z "$force" ]; then
        if [ -z "$avail" ] || ! dpkg --compare-versions "$avail" gt "$cur" 2>/dev/null; then
            echo "  - $name 已安装 ($cur)"
            return 0
        fi
        echo "  - 升级 $name  $cur -> $avail"
    elif [ -n "$force" ] && [ -n "$cur" ]; then
        echo "  - 强制重装 $name ($cur)"
    fi
    rel=$(pkg_file "$name")
    if [ -z "$rel" ]; then
        warn "$name 不在索引中，跳过"
        return 1
    fi
    deb="$DEBS/$(basename "$rel")"
    if [ ! -s "$deb" ]; then
        echo "  - 下载 $name"
        curl -4 -sL --retry 3 --connect-timeout 20 -o "$deb" "$BASE/$rel" || { warn "$name 下载失败"; return 1; }
    fi
    if [ "$(wc -c < "$deb")" -lt 2000 ]; then
        warn "$name 包体异常（$(wc -c < "$deb") 字节），跳过"
        rm -f "$deb"
        return 1
    fi
    echo "  - 写入 $name"
    DEBIAN_FRONTEND=noninteractive dpkg -i --force-confnew --force-confdef "$deb" </dev/null >/dev/null 2>&1
    if dpkg -s "$name" 2>/dev/null | grep -q "install ok installed"; then
        return 0
    fi
    echo "  - 重试配置 $name"
    DEBIAN_FRONTEND=noninteractive dpkg --configure -a </dev/null >/dev/null 2>&1
    if dpkg -s "$name" 2>/dev/null | grep -q "install ok installed"; then
        return 0
    fi
    warn "$name 安装未完成"
    return 1
}

step "安装基础依赖"
for p in libc++ libsqlite libicu c-ares libexpat libandroid-support zlib openssl; do
    install_pkg "$p"
done

step "安装 Node.js"
install_pkg nodejs-lts || die "nodejs-lts 安装失败"
node_out=$("$T/bin/node" -v 2>&1)
if [ $? -ne 0 ]; then
    warn "node 启动失败：$(printf "%s" "$node_out" | head -3 | tr "\n" " ")"
    echo "  - 依赖库版本落后，强制升级 libc++ / libandroid-support / libicu"
    install_pkg libc++ force
    install_pkg libandroid-support force
    install_pkg libicu force
    install_pkg libc++ force
    node_out=$("$T/bin/node" -v 2>&1)
    [ $? -eq 0 ] || die "node 无法运行：$(printf "%s" "$node_out" | head -3 | tr "\n" " ")"
fi
ok "node $node_out"

step "安装 npm"
install_pkg npm || warn "npm 未装成功"
"$T/bin/npm" -v >/dev/null 2>&1 || die "npm 无法运行"
ok "npm $("$T/bin/npm" -v)"

step "安装命令行工具"
for p in git ripgrep fd; do
    install_pkg "$p"
done

step "安装 DSH"
NM="$T/lib/node_modules"
DJS="$NM/@deepseek-ai/dsh/lib/bin.js"
if [ -f "$DJS" ] && head -3 "$DJS" 2>/dev/null | grep -q "T=/data/data/com.termux"; then
    warn "检测到 bin.js 被包装覆盖，清理后重装 DSH"
    rm -rf "$NM/@deepseek-ai"
    rm -f "$T/bin/dsh"
fi
if [ -f "$DJS" ]; then
    ok "DSH 已存在，跳过 npm 安装"
else
    cd /data/local/tmp || die "无法进入 /data/local/tmp"
    echo "  - npm install（可能耗时数分钟）"
    "$T/bin/npm" i -g --ignore-scripts --no-audit --no-fund @deepseek-ai/dsh </dev/null 2>&1 | tail -5
    [ -f "$DJS" ] || die "DSH 安装失败"
fi
ok "DSH 已就位"

step "修补 node-addon-require-builtin（android-arm64 无原生绑定）"
RB=$(find "$NM" -path '*node-addon-require-builtin/lib/index.js' 2>/dev/null | head -1)
if [ -n "$RB" ]; then
    [ -f "$RB.orig" ] || cp "$RB" "$RB.orig"
    cat > "$RB" <<'JSEOF'
'use strict';
const { builtinModules } = require('module');
function requireBuiltin(moduleId) { return require(moduleId); }
function isAllowedInternalId(id) {
  return typeof id === 'string' && (id.startsWith('internal/') || builtinModules.includes(id));
}
function getBindingInfo() {
  return { backend: 'js-require', abi: 'napi', platform: process.platform + '-' + process.arch, source: 'dsh-android-patch' };
}
module.exports = { requireBuiltin, isAllowedInternalId, getBindingInfo };
JSEOF
    ok "已修补 $RB"
else
    warn "未找到 node-addon-require-builtin"
fi

step "修补 flock（android 平台不支持）"
FL=$(find "$NM" -path '*node-addon-system/lib/flock.js' 2>/dev/null | head -1)
if [ -n "$FL" ]; then
    [ -f "$FL.orig" ] || cp "$FL" "$FL.orig"
    cat > "$FL" <<'FLEOF'
export async function tryLockExclusive(fd) { return; }
FLEOF
    ok "已修补 $FL"
else
    warn "未找到 flock.js"
fi

step "写入 dsh 启动包装"
rm -f "$T/bin/dsh"
cat > "$T/bin/dsh" <<'DSHEOF'
#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
[ -n "$TMPDIR" ] || export TMPDIR=$T/tmp
exec "$T/bin/node" --expose-internals "$T/lib/node_modules/@deepseek-ai/dsh/lib/bin.js" "$@"
DSHEOF
chmod 755 "$T/bin/dsh"

step "生成 profile 骨架"
cd "$WS" || die "无法进入工作区"
DSH_PERMISSION_MODE=danger-full-access "$T/bin/dsh" --profile web --dump-config </dev/null >/dev/null 2>&1
ok "profile 已生成"

step "写入完整权限 patch"
cat > "$DSH_HOME/profiles/web/cordis.patch.yml" <<'PATCHEOF'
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
mkdir -p "$DSH_HOME/storages"
"$T/bin/node" -e '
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
' "$DSH_HOME/storages/workspace.json" "$WS" </dev/null
ok "工作区 $WS 已登记"

step "写入控制服务"
cat > /data/local/tmp/dsh-control.js <<'CTLEOF'
const http = require('http');
const { execFile } = require('child_process');
const fs = require('fs');
const os = require('os');

const PORT = 63616;
const HOME = '/data/data/com.termux/files/home';
const LOG = HOME + '/.dsh-run/web.log';
const BOOT = '/data/local/tmp/dsh-web-boot.sh';
const STOP = '/data/local/tmp/dsh-web-stop.sh';

function run(cmd, args, cb) {
  execFile(cmd, args, { timeout: 120000 }, (err, stdout, stderr) => {
    cb(err, (stdout || '') + (stderr || ''));
  });
}

function readUrl() {
  try {
    const txt = fs.readFileSync(LOG, 'utf8');
    const m = txt.match(/http:\/\/[^\s"']+/g);
    return m ? m[m.length - 1] : '';
  } catch (e) { return ''; }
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
    const net = require('net');
    const s = net.connect(63615, '127.0.0.1');
    s.setTimeout(1500);
    s.on('connect', () => { s.end(); send(200, { running: true, port: 63615, url: readUrl() }); });
    s.on('timeout', () => { s.destroy(); send(200, { running: false, port: 63615, url: '' }); });
    s.on('error', () => send(200, { running: false, port: 63615, url: '' }));
    return;
  }
  if (path === '/start') {
    return run('/system/bin/sh', [BOOT], (err, out) => send(200, { ok: !err, output: out.slice(-4000), url: readUrl() }));
  }
  if (path === '/stop') {
    return run('/system/bin/sh', [STOP], (err, out) => send(200, { ok: !err, output: out.slice(-2000) }));
  }
  send(404, { error: 'not found' });
});

server.listen(PORT, '127.0.0.1', () => console.log('control listening on ' + PORT));
CTLEOF

cat > /data/local/tmp/dsh-web-boot.sh <<'BOOTEOF'
#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T
export HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp
export DSH_HOME=$HOME/.dsh
export DSH_PERMISSION_MODE=danger-full-access
export TERM=xterm-256color
export LANG=en_US.UTF-8

PORT=${1:-63615}
HOST=${2:-127.0.0.1}
RUN=$HOME/.dsh-run
LOG=$RUN/web.log
PIDF=$RUN/web.pid

mkdir -p "$RUN" /data/dsh-workspace
chown -R "$(stat -c %u /data/data/com.termux/files)":"$(stat -c %g /data/data/com.termux/files)" "$RUN" /data/dsh-workspace 2>/dev/null
chmod 755 "$RUN"

if [ -f "$PIDF" ]; then
  OLD=$(cat "$PIDF" 2>/dev/null)
  [ -n "$OLD" ] && kill "$OLD" 2>/dev/null
fi
pkill -f 'dsh/lib/bin.js' 2>/dev/null
sleep 1

rm -f "$LOG"
: > "$LOG"
cd /data/dsh-workspace || exit 1

setsid "$T/bin/node" --expose-internals \
  "$T/lib/node_modules/@deepseek-ai/dsh/lib/bin.js" \
  --profile web --host "$HOST" --port "$PORT" --no-open \
  >> "$LOG" 2>&1 < /dev/null &
echo $! > "$PIDF"

chmod 666 "$LOG" "$PIDF" 2>/dev/null

i=0
while [ $i -lt 60 ]; do
  if "$T/bin/node" -e "const n=require('net');const s=n.connect($PORT,'$HOST');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
    echo "READY"
    grep -o 'http://[^ ]*' "$LOG" | tail -1
    exit 0
  fi
  i=$((i+1))
  sleep 1
done
echo "TIMEOUT"
tail -25 "$LOG"
exit 1
BOOTEOF

cat > /data/local/tmp/dsh-web-stop.sh <<'STOPEOF'
#!/system/bin/sh
T=/data/data/com.termux/files/usr
export HOME=/data/data/com.termux/files/home
PIDF=$HOME/.dsh-run/web.pid
if [ -f "$PIDF" ]; then
  OLD=$(cat "$PIDF" 2>/dev/null)
  [ -n "$OLD" ] && kill "$OLD" 2>/dev/null
fi
pkill -f 'dsh/lib/bin.js' 2>/dev/null
rm -f "$PIDF"
echo "STOPPED"
STOPEOF

cat > /data/local/tmp/start-control.sh <<'SCEOF'
#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T
export HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp
RUN=$HOME/.dsh-run
mkdir -p "$RUN"
pkill -f 'dsh-control.js' 2>/dev/null
sleep 1
setsid "$T/bin/node" /data/local/tmp/dsh-control.js >> "$RUN/control.log" 2>&1 < /dev/null &
echo $! > "$RUN/control.pid"
chmod 666 "$RUN/control.log" "$RUN/control.pid" 2>/dev/null
echo "CONTROL_STARTED"
SCEOF

chmod 755 /data/local/tmp/dsh-control.js /data/local/tmp/dsh-web-boot.sh \
          /data/local/tmp/dsh-web-stop.sh /data/local/tmp/start-control.sh
ok "控制服务脚本已写入"

step "写入 Termux 侧命令"
rm -f "$T/bin/dsh-start" "$T/bin/dsh-stop" "$T/bin/dsh-status"
cat > "$T/bin/dsh-start" <<'L1EOF'
#!/data/data/com.termux/files/usr/bin/bash
PORT=${1:-63615}
HOST=${2:-127.0.0.1}
exec su -c "sh /data/local/tmp/dsh-web-boot.sh $PORT $HOST"
L1EOF

cat > "$T/bin/dsh-stop" <<'L2EOF'
#!/data/data/com.termux/files/usr/bin/bash
exec su -c "sh /data/local/tmp/dsh-web-stop.sh"
L2EOF

cat > "$T/bin/dsh-status" <<'L3EOF'
#!/data/data/com.termux/files/usr/bin/bash
T=/data/data/com.termux/files/usr
PORT=${1:-63615}
RUN=$HOME/.dsh-run
if "$T/bin/node" -e "const n=require('net');const s=n.connect($PORT,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
  echo "运行中（端口 $PORT 可连）"
  URL=$(grep -o 'http://[^ ]*' "$RUN/web.log" 2>/dev/null | tail -1)
  [ -n "$URL" ] && echo "$URL"
else
  echo "未运行（端口 $PORT 无响应）"
  [ -f "$RUN/web.log" ] && { echo "--- 日志尾 ---"; tail -8 "$RUN/web.log"; }
fi
L3EOF

chmod 755 "$T/bin/dsh-start" "$T/bin/dsh-stop" "$T/bin/dsh-status"

step "写入开机自启"
mkdir -p /data/adb/service.d
cat > /data/adb/service.d/50-dsh.sh <<'ATSEOF'
#!/system/bin/sh
sleep 25
sh /data/local/tmp/start-control.sh
sh /data/local/tmp/dsh-web-boot.sh
ATSEOF
chmod 755 /data/adb/service.d/50-dsh.sh
rm -f /data/adb/service.d/99-dsh-web.sh

step "修正属主"
chown -R "$TUID":"$TGID" "$T" "$TU/home" 2>/dev/null
chown -R "$TUID":"$TGID" "$WS" 2>/dev/null
chmod 666 "$RUN"/* 2>/dev/null
ok "属主已修正为 $TUID:$TGID"

step "启动服务"
sh /data/local/tmp/start-control.sh
sh /data/local/tmp/dsh-web-boot.sh 2>&1 | tail -5

step "校验"
if "$T/bin/node" -e "const n=require('net');const s=n.connect(63615,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
    ok "DSH web 正在监听 63615"
else
    warn "DSH web 未监听，请查看 $RUN/web.log"
fi

echo "DONE"
