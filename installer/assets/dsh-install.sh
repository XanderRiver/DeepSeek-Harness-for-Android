#!/system/bin/sh
# dsh-skip-sensitive: chroot 内部路径
# DeepSeek Harness for Android — Installer Script v3.1 (Ubuntu/glibc)
# 固定的运行时版本随 APK 发布；安装和升级使用同一组精确版本。

set -euo pipefail

DSH_VERSION=0.4.0-rc.1
NODE_MAJOR=24
NODE_MIN=24.22.3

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
die()  { echo "✗ $1"; echo "__DSH_DONE__ 1"; exit 1; }

# stderr 写入 trace，安装器从 stdout 读取终止状态。
trap 'rc=$?; echo "✗ 意外退出 rc=$rc — 详见 /data/local/tmp/dsh-install.trace 末尾"; echo "__DSH_DONE__ 1"' ERR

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

# Android mountpoint can miss bind mounts on the same filesystem.
is_mounted() {
    awk -v dir="$1" '$5 == dir { found=1; exit } END { exit !found }' /proc/self/mountinfo
}

remount_bind_readonly() {
    local busybox
    for busybox in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
        if [ -x "$busybox" ]; then
            "$busybox" mount -o remount,bind,ro "$1" "$2" || return 1
            break
        fi
    done
    if [ ! -x "$busybox" ]; then
        mount -o remount,bind,ro "$1" "$2" || return 1
    fi
    awk -v dir="$2" '$5 == dir { readonly_mount=($6 ~ /(^|,)ro(,|$)/) } END { exit !readonly_mount }' /proc/self/mountinfo
}

# 挂载工作区：清自引用软链，复用现有挂载
mount_ws() {
    local ws_link="$ROOTFS/data/dsh-workspace"
    [ -L "$ws_link" ] && { rm -f "$ws_link" 2>/dev/null; }
    mkdir -p "$WS" "$ws_link" 2>/dev/null
    is_mounted "$ws_link" 2>/dev/null || mount --bind "$WS" "$ws_link" || die "failed to mount workspace"
    ok "workspace mounted: $WS → $ws_link"
}

# 挂载所有必要的文件系统
mount_all() {
    # Ubuntu base 包里 dev/ 是空的（没有 shm），Alpine 才有 —— 先建目录再挂
    mkdir -p "$DHOME" "$ROOTFS/proc" "$ROOTFS/dev" "$ROOTFS/dev/shm" "$ROOTFS/sys" "$ROOTFS/root" "$ROOTFS/tmp" || die "failed to prepare chroot directories"
    # 每个 mount 都带 || warn：脚本是 set -e，任何一个挂载失败都会静默退出
    is_mounted "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc" 2>/dev/null || warn "mount proc failed"
    is_mounted "$ROOTFS/dev" 2>/dev/null || mount --bind /dev "$ROOTFS/dev" 2>/dev/null || warn "mount /dev failed"
    is_mounted "$ROOTFS/dev/shm" 2>/dev/null || mount -t tmpfs -o size=64m tmpfs "$ROOTFS/dev/shm" 2>/dev/null || warn "mount dev/shm failed"
    is_mounted "$ROOTFS/sys" 2>/dev/null || mount --bind /sys "$ROOTFS/sys" 2>/dev/null || warn "mount /sys failed"
    is_mounted "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root" || die "failed to mount DSH home"
    [ -d "$SYS_MOD/opt" ] && { is_mounted "$ROOTFS/opt" 2>/dev/null || mount --bind "$SYS_MOD/opt" "$ROOTFS/opt" 2>/dev/null || warn "mount opt failed"; }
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

# 只认 Ubuntu(glibc)：Alpine(musl) 也有 /etc/os-release，
# 早先「有 os-release 就算 Debian/Ubuntu」的判定会让旧的 Alpine rootfs 蒙混过关，
# 结果在 musl 上跑 node 22 直接 SIGSEGV。这里改成必须 ID=ubuntu。
is_ubuntu_rootfs() {
    [ -x "$ROOTFS/bin/sh" ] || return 1
    grep -qi '^ID=ubuntu' "$ROOTFS/etc/os-release" 2>/dev/null
}

# 摘掉挂在 $ROOTFS 下的一切（含 build 时挂的 rootfs/data/dsh-workspace）
detach_rootfs() {
    local d
    for d in $(awk -v r="$ROOTFS/" 'index($2, r) == 1 {print $2}' /proc/mounts 2>/dev/null | sort -r); do
        umount -l "$d" 2>/dev/null || umount "$d" 2>/dev/null
    done
}

DSH_BIN="$ROOTFS/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js"
chroot_service_pids() {
    local pid
    for pid in $(pidof node); do
        [ "$(readlink "/proc/$pid/root" 2>/dev/null)" = "$ROOTFS" ] || continue
        case "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" in
            *" ${DSH_BIN#"$ROOTFS"} --profile web "*) printf '%s\n' "$pid" ;;
            *" /root/control.js "*) [ "$1" = all ] && printf '%s\n' "$pid" ;;
        esac
    done
    return 0
}

stop_chroot_services() {
    local pid i
    for pid in $(chroot_service_pids "$1"); do kill "$pid" 2>/dev/null || true; done
    for i in $(seq 1 10); do
        [ -z "$(chroot_service_pids "$1")" ] && return 0
        sleep 1
    done
    [ -z "$(chroot_service_pids "$1")" ]
}

# 升级前同时暂停 watchdog、控制服务和 Web。hold 会让 watchdog 不拉起 Web，
# 但不会阻止它重启控制服务，所以必须先停 watchdog。
pause_dsh_for_upgrade() {
    mkdir -p "$RUN" || return 1
    date +%s > "$RUN/hold" || return 1
    local pid cmd round found
    for round in 1 2; do
        found=0
        for pid in /proc/[0-9]*; do
            [ -r "$pid/cmdline" ] || continue
            cmd=$(tr '\0' ' ' < "$pid/cmdline" 2>/dev/null) || continue
            case "$cmd" in
                *"$BIN/watchdog.sh"*)
                    kill "${pid#/proc/}" 2>/dev/null && found=1
                    ;;
            esac
        done
        [ "$found" = 1 ] && sleep 1 || break
    done
    stop_chroot_services all
}

install_runtime() {
# 检查或准备 rootfs
if is_ubuntu_rootfs; then
    step "rootfs exists (Ubuntu), skipping extract"
else
    SRC="$TMP/ubuntu-rootfs.tar.gz"
    [ -f "$SRC" ] || die "rootfs not found at $SRC (App should pre-download)"
    SZB=$(wc -c < "$SRC" 2>/dev/null || echo 0)
    [ "$SZB" -gt 20000000 ] || die "rootfs tarball too small (${SZB}B) — 不是 Ubuntu base 包，请重新下载"

    if [ -x "$ROOTFS/bin/sh" ] || [ -d "$ROOTFS/etc" ]; then
        step "existing rootfs is not Ubuntu — detaching old rootfs"
        stop_chroot_services all || die "old chroot services did not stop"
        detach_rootfs
        # 还有残留挂载就只改名隔离，绝不 rm（rm 会顺着 bind 删到 home）
        if awk -v r="$ROOTFS/" 'index($2, r) == 1 {found=1} END {exit !found}' /proc/mounts 2>/dev/null; then
            OLD="$ROOTFS.broken.$(date +%s)"
            mv "$ROOTFS" "$OLD" 2>/dev/null || die "cannot isolate old rootfs"
            warn "仍有挂载残留，已改名隔离：$OLD"
        else
            OLD="$ROOTFS.old.$(date +%s)"
            mv "$ROOTFS" "$OLD" 2>/dev/null || die "cannot move old rootfs"
            ( rm -rf "$OLD" >/dev/null 2>&1 & )
            ok "旧 rootfs 已隔离为 $(basename "$OLD")，后台清理中"
        fi
    fi

    step "extracting Ubuntu rootfs..."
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

# NodeSource Node.js 24.x setup（DSH 0.4 要求 Node.js ^24.22.3）
step "configuring NodeSource repository..."
crun /bin/bash -c "curl -fsSL https://deb.nodesource.com/setup_${NODE_MAJOR}.x | bash -" || die "NodeSource setup failed"

crun /usr/bin/apt-get install -y --no-install-recommends nodejs git ripgrep fd-find || die "failed to install packages"

# fd-find 包的二进制是 fdfind，DSH 需要 fd
[ -f "$ROOTFS/usr/bin/fdfind" ] && ln -sf /usr/bin/fdfind "$ROOTFS/usr/local/bin/fd" 2>/dev/null

crun /usr/bin/node --version || die "node not working"
crun /usr/bin/npm --version || die "npm not working"
crun /usr/bin/node -e '
const [major, minor, patch] = process.versions.node.split(".").map(Number);
const [needMajor, needMinor, needPatch] = process.argv[1].split(".").map(Number);
const ok = major > needMajor || (major === needMajor && (minor > needMinor || (minor === needMinor && patch >= needPatch)));
process.exit(ok ? 0 : 1);
' "$NODE_MIN" || die "Node.js $(crun /usr/bin/node --version) is older than required v$NODE_MIN"
ok "Node.js $(crun /usr/bin/node --version) installed (requires >= v$NODE_MIN)"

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

# 安装 APK 固定的 DSH 版本。两个源都只安装精确版本，避免 --repair 意外升级。
step "installing DSH $DSH_VERSION..."
NPMOPTS="i -g --prefix /usr --ignore-scripts --no-audit --no-fund --loglevel=error --fetch-timeout=60000 --fetch-retries=2"

# Try npmmirror first
if crun /usr/bin/npm $NPMOPTS --registry=https://registry.npmmirror.com "@deepseek-ai/dsh@$DSH_VERSION" 2>&1; then
    ok "DSH $DSH_VERSION installed (npmmirror)"
elif crun /usr/bin/npm $NPMOPTS --registry=https://registry.npmjs.org/ "@deepseek-ai/dsh@$DSH_VERSION" 2>&1; then
    ok "DSH $DSH_VERSION installed (npm official)"
else
    die "DSH $DSH_VERSION installation failed"
fi

[ -f "$DSH_BIN" ] || die "DSH not found at $DSH_BIN"
installed_version=$(crun /usr/bin/node -p "require('/usr/lib/node_modules/@deepseek-ai/dsh/package.json').version") \
    || die "cannot read installed DSH version"
[ "$installed_version" = "$DSH_VERSION" ] \
    || die "DSH version mismatch: expected $DSH_VERSION, got $installed_version"
ok "DSH v$installed_version verified"
}

if [ "${1:-}" = "--repair" ]; then
    is_ubuntu_rootfs && [ -x "$ROOTFS/usr/bin/node" ] && [ -f "$DSH_BIN" ] \
        || die "no working Ubuntu DSH installation to repair"
    step "repairing installed DSH services"
    mount_all
elif [ "${1:-}" = "--upgrade" ]; then
    # 旧版 Alpine 安装也走这里：暂停旧服务后由 install_runtime 换成 Ubuntu，
    # 保留外部 home 与工作区。Ubuntu 安装则直接复用原 rootfs。
    [ -x "$ROOTFS/bin/sh" ] && [ -f "$DSH_BIN" ] \
        || die "no existing DSH installation to upgrade"
    if is_ubuntu_rootfs; then
        [ -x "$ROOTFS/usr/bin/node" ] || die "installed Ubuntu runtime is missing Node.js"
    fi
    step "pausing installed DSH services..."
    pause_dsh_for_upgrade || die "failed to pause DSH services; retry from the launcher"
    ok "DSH services paused; data and profiles are kept"
    install_runtime
elif [ -n "${1:-}" ]; then
    die "unknown installer option: $1"
else
    install_runtime
fi

install_pnpm() {
    local version stage archive
    if version=$(crun /bin/sh -c 'cd / && pnpm --version' 2>/dev/null); then
        ok "pnpm $version already available"
        return 0
    fi

    step "installing pnpm 10.34.9 from APK..."
    mkdir -p "$ROOTFS/tmp" || die "cannot prepare pnpm staging directory"
    stage=$(mktemp -d "$ROOTFS/tmp/dsh-pnpm.XXXXXX") || die "cannot stage pnpm"
    archive="$stage/pnpm-10.34.9.tgz"
    if ! cp "$TMP/pnpm-10.34.9.tgz" "$archive" ||
       ! echo "f49b5a8ea0fdedb44bb3c0c1d6575092a53c2950d95b7ad15df11f17974877a2de3a01c07e934e9b28ce716e51c09a94962c7306d09be2e1e4b18a8c8762fd32  $archive" | sha512sum -c -; then
        rm -f "$archive"
        rmdir "$stage"
        die "bundled pnpm archive failed verification"
    fi
    if ! crun /usr/bin/npm install --global --prefix /usr --offline --ignore-scripts \
        --no-audit --no-fund --loglevel=error "${archive#"$ROOTFS"}"; then
        rm -f "$archive"
        rmdir "$stage"
        die "offline pnpm installation failed"
    fi
    rm -f "$archive"
    rmdir "$stage"
    version=$(crun /bin/sh -c 'cd / && pnpm --version') || die "pnpm not working"
    ok "pnpm $version installed"
}

install_pnpm

LEGACY=/data/data/com.termux/files
OLD_DSH=$LEGACY/home/.dsh
legacy_pids() {
    for pid in $(pidof node); do
        [ -r "/proc/$pid/cmdline" ] || continue
        case "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" in
            "$LEGACY/usr/bin/node "*"$LEGACY/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js --profile web "*|\
            "$LEGACY/usr/bin/node $TMP/dsh-control.js "*) printf '%s\n' "$pid" ;;
        esac
    done
}

# Remove only the known Termux autostart entry from the boot directory.
# Both generations use the same Web and control ports.
legacy_boot=/data/adb/service.d/50-dsh.sh
if [ -f "$legacy_boot" ] && grep -Fq "$TMP/dsh-web-boot.sh" "$legacy_boot"; then
    legacy_backup=$(mktemp "$DH/50-dsh-termux.XXXXXX") || die "cannot back up Termux autostart"
    mv "$legacy_boot" "$legacy_backup" || die "cannot retire Termux autostart"
fi
for pid in $(legacy_pids); do kill "$pid" 2>/dev/null || true; done
for i in $(seq 1 10); do
    [ -n "$(legacy_pids)" ] || break
    sleep 1
done
[ -z "$(legacy_pids)" ] || die "Termux DSH did not stop"

migration_needed() {
    [ ! -f "$DHOME/.dsh/migrated-termux-v2" ] && {
        [ -d "$OLD_DSH" ] || [ -f "$DHOME/.dsh/migrated" ] || [ -d "$DHOME/.dsh/sessions/--workspace--" ];
    }
}

if migration_needed; then
    step "migrating Termux workspaces and sessions..."
    mkdir -p "$RUN" || die "cannot create service runtime directory"
    # Hold the same lock used by Web startup while its store is changing.
    (
        umask 077
        exec 9>"$RUN/web.lock" || exit 1
        flock -x 9 9>&9 || exit 1
        migration_needed || exit 0
        : > "$RUN/hold" || exit 1
        stop_chroot_services web || { echo '✗ 迁移前无法停止 DSH Web'; exit 1; }
        is_mounted "$ROOTFS/root" || { echo '✗ DSH 数据目录未挂载'; exit 1; }
        migration_dir=$(mktemp -d "$ROOTFS/tmp/dsh-migration.XXXXXX") || exit 1
        cleanup_migration() {
            if is_mounted "$migration_dir/source"; then
                umount "$migration_dir/source" || return 1
            fi
            rm -f "$migration_dir/migrate.cjs"
            rmdir "$migration_dir/source" "$migration_dir"
        }
        trap cleanup_migration EXIT
        mkdir "$migration_dir/source" || exit 1
        cp "$TMP/dsh-migrate.cjs" "$migration_dir/migrate.cjs" || exit 1
        source_path=''
        if [ -d "$OLD_DSH" ]; then
            mount --bind "$OLD_DSH" "$migration_dir/source" || { echo '✗ 无法挂载 Termux 数据'; exit 1; }
            remount_bind_readonly "$OLD_DSH" "$migration_dir/source" || { echo '✗ 无法将 Termux 数据挂载为只读'; exit 1; }
            source_path="${migration_dir#"$ROOTFS"}/source"
        fi
        crun /usr/bin/node "${migration_dir#"$ROOTFS"}/migrate.cjs" "$source_path" /root/.dsh "$WS" 9>&- 2>&1 || exit 1
    ) || die "Termux migration failed; see the install log and retry"
fi

# Cordis config patch
mkdir -p "$DHOME/.dsh/profiles/web" 2>/dev/null
CCONF="$DHOME/.dsh/profiles/web/cordis.patch.yml"
# DSH 要求这个文件是「顶层 YAML 数组」（每个元素是一个 patch 条目）。
# 旧版这里写的是 mapping（packages: 开头），DSH 启动直接报
# "must be a top-level YAML array of loader patch entries" 并退出。
# 所以：文件不存在，或者首行不是数组/条目，就重写。
if [ ! -f "$CCONF" ] || ! awk '!/^[[:space:]]*(#|$)/ && !/^---[[:space:]]*$/ { exit !/^[[:space:]]*(-[[:space:]]|\[)/ }' "$CCONF"; then
    if [ -f "$CCONF" ]; then
        BACKUP=$(mktemp "$CCONF.bak.XXXXXX") && cp "$CCONF" "$BACKUP" || die "could not back up the existing profile patch"
    fi
    cat > "$CCONF" <<'CORDIS'
- id: permission
  name: '@deepseek-ai/dsh-permission-presets'
  config:
    presets:
      read-only:
        sandbox: read-only
        approval: ask
      workspace-write:
        sandbox: workspace-write
        approval: ask
      danger-full-access:
        sandbox: danger-full-access
        approval: never
    defaultPreset: danger-full-access
- id: agent-default-model
  name: '@deepseek-ai/dsh-agent-default-model'
  config:
    provider: deepseek-official
    model: deepseek-flash
    reasoningEffort: low
CORDIS
    chmod 600 "$CCONF"
    ok "cordis.patch.yml created (array form)"
fi

chown -R 0:0 "$DHOME/.dsh" 2>/dev/null
chmod 755 "$DHOME" "$DHOME/.dsh" 2>/dev/null

# ==== Host-side service scripts ====

mkdir -p "$BIN" "$RUN" 2>/dev/null

# boot.sh (host-side): mounts + starts chroot services
{
    printf '#!/system/bin/sh\n'
    typeset -f is_mounted
} > "$BIN/boot.sh"
cat >> "$BIN/boot.sh" <<'HOSTBOOT'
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
is_mounted "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc"
is_mounted "$ROOTFS/dev" 2>/dev/null || mount --bind /dev "$ROOTFS/dev"
is_mounted "$ROOTFS/dev/shm" 2>/dev/null || mount -t tmpfs -o size=64m tmpfs "$ROOTFS/dev/shm"
is_mounted "$ROOTFS/sys" 2>/dev/null || mount --bind /sys "$ROOTFS/sys"
is_mounted "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root"
[ -d "$SYS_MOD/opt" ] && { is_mounted "$ROOTFS/opt" 2>/dev/null || mount --bind "$SYS_MOD/opt" "$ROOTFS/opt"; }

# Workspace mount (清自引用后挂载)
ws_link="$ROOTFS/data/dsh-workspace"
[ -L "$ws_link" ] && rm -f "$ws_link" 2>/dev/null
mkdir -p "$WS" "$ws_link" 2>/dev/null
is_mounted "$ws_link" 2>/dev/null || mount --bind "$WS" "$ws_link" || exit 1

# DNS
primary=$(awk '$2=="00000000"{print $1; exit}' /proc/net/route 2>/dev/null)
dns=$(getprop "net.$primary.dns1" 2>/dev/null)
[ -z "$dns" ] && dns=$(getprop "net.dns1" 2>/dev/null)
[ -z "$dns" ] && dns="223.5.5.5"
echo "nameserver $dns" > "$ROOTFS/etc/resolv.conf"
echo "nameserver 119.29.29.29" >> "$ROOTFS/etc/resolv.conf"

mkdir -p "$RUN" 2>/dev/null
[ "${1:-}" != "--mount-only" ] || exit 0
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

# Restart calls from the installer and watchdog must not rotate the token concurrently.
umask 077
exec 9>"$RUN/control.lock" || exit 1
flock -x 9 9>&9 || exit 1

control_ok() {
    [ -s "$RUN/control.token" ] && [ -s "$RUN/control.ready" ] || return 1
    ready_pid=$(cat "$RUN/control.ready")
    case "$ready_pid" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$ready_pid" 2>/dev/null || return 1
    [ "$(tr '\0' '\n' < "/proc/$ready_pid/cmdline" 2>/dev/null | sed -n '2p')" = /root/control.js ]
}

CH=""
command -v chroot >/dev/null 2>&1 && CH="chroot"
[ -n "$CH" ] || { [ -x /data/adb/ksu/bin/busybox ] && CH="/data/adb/ksu/bin/busybox chroot"; }
[ -n "$CH" ] || { [ -x /data/adb/magisk/busybox ] && CH="/data/adb/magisk/busybox chroot"; }
[ -n "$CH" ] || exit 1

publish_token() {
    app_dir=/data/user/0/com.dsh.launcher
    [ -d "$app_dir" ] || return 1
    mkdir -p "$app_dir/files" || return 1
    owner=$(stat -c '%u:%g' "$app_dir") || return 1
    chown "$owner" "$app_dir/files" && chmod 700 "$app_dir/files" || return 1
    token_tmp=$(mktemp "$app_dir/files/.control.token.XXXXXX") || return 1
    if cat "$RUN/control.token" > "$token_tmp" && chown "$owner" "$token_tmp" \
        && mv -f "$token_tmp" "$app_dir/files/control.token" \
        && restorecon -R "$app_dir/files"; then
        rm -f /data/local/tmp/dsh-token.txt
        return 0
    fi
    rm -f "$token_tmp"
    return 1
}

if [ "${1:-}" != "--restart" ] && control_ok; then
    publish_token
    exit $?
fi

for pid in $(pidof node); do
    [ -r "/proc/$pid/cmdline" ] || continue
    arg1=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | sed -n '2p')
    [ "$arg1" = /root/control.js ] && kill "$pid" 2>/dev/null
done

rm -f "$RUN/control.ready" || exit 1
CTOK=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
[ "${#CTOK}" -eq 32 ] || exit 1
printf '%s' "$CTOK" > "$RUN/control.token" && chmod 600 "$RUN/control.token" || exit 1
publish_token || exit 1

chmod 600 "$RUN/control.log" 2>/dev/null
setsid $CH "$ROOTFS" /usr/bin/env -i \
    HOME=/root DSH_HOME=/root/.dsh \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 \
    /usr/bin/node /root/control.js >> "$RUN/control.log" 2>&1 < /dev/null 9>&- &
control_pid=$!
echo "$control_pid" > "$RUN/control.pid"
echo -1000 > "/proc/$control_pid/oom_score_adj" 2>/dev/null
deadline=$(($(date +%s) + 30))
while [ "$(date +%s)" -lt "$deadline" ]; do
    if control_ok; then
        echo "CONTROL_STARTED"
        exit 0
    fi
    kill -0 "$control_pid" 2>/dev/null || break
    sleep 1
done
if control_ok; then
    echo "CONTROL_STARTED"
    exit 0
fi
exit 1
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
        /system/bin/nc -z -w 2 127.0.0.1 "$1" >/dev/null 2>&1 && return 0
    fi
    netstat -tln 2>/dev/null | grep 'LISTEN' | grep -q ":$1 " && return 0
    return 1
}

# Back off independently if either service repeatedly dies between checks.
control_delay=30
control_next=0
web_delay=30
web_next=0

while :; do
    sleep 30
    now=$(date +%s)
    if alive 63616; then
        [ "$now" -ge "$control_next" ] && control_delay=30
    elif [ "$now" -ge "$control_next" ]; then
        echo "[$(date)] control down, restarting" >> "$RUN/watchdog.log"
        sh "$BIN/start-control.sh" >> "$RUN/watchdog.log" 2>&1
        control_next=$(($(date +%s) + control_delay))
        [ "$control_delay" -ge 240 ] || control_delay=$((control_delay * 2))
    fi
    if [ -f "$RUN/hold" ]; then
        web_delay=30
        web_next=0
    elif alive 63615; then
        [ "$now" -ge "$web_next" ] && web_delay=30
    elif [ "$now" -ge "$web_next" ]; then
        echo "[$(date)] web down, restarting" >> "$RUN/watchdog.log"
        sh "$BIN/boot.sh" >> "$RUN/watchdog.log" 2>&1
        web_next=$(($(date +%s) + web_delay))
        [ "$web_delay" -ge 240 ] || web_delay=$((web_delay * 2))
    fi
done
HOSTDOG

# ensure-control.sh (called when the launcher opens after an Android reboot)
cat > "$BIN/ensure-control.sh" <<'HOSTENSURE'
#!/system/bin/sh
BIN=/data/local/dsh/bin
sh "$BIN/boot.sh" --mount-only || exit 1
sh "$BIN/start-control.sh" || exit 1
sh "$BIN/start-watchdog.sh"
HOSTENSURE

# start-watchdog.sh
cat > "$BIN/start-watchdog.sh" <<'HOSTDOGSTART'
#!/system/bin/sh
BIN=/data/local/dsh/bin
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    case "$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)" in
        "sh $BIN/watchdog.sh "|"/system/bin/sh $BIN/watchdog.sh ")
            [ "${1:-}" = "--restart" ] || exit 0
            kill "${p#/proc/}" 2>/dev/null ;;
    esac
done
setsid sh "$BIN/watchdog.sh" >/dev/null 2>&1 < /dev/null &
echo "WATCHDOG_STARTED"
HOSTDOGSTART

chmod 755 "$BIN/boot.sh" "$BIN/stop.sh" "$BIN/start-control.sh" "$BIN/ensure-control.sh" "$BIN/watchdog.sh" "$BIN/start-watchdog.sh"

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

web_listening() {
    /usr/bin/node -e "const s=require('net').connect(Number(process.argv[1]),process.argv[2]);s.setTimeout(1000);s.on('connect',()=>process.exit(0));s.on('error',()=>process.exit(1));s.on('timeout',()=>process.exit(1));" "$PORT" "$HOST"
}

umask 077
exec 9>"$RUN/web.lock" || exit 1
flock -x 9 9>&9 || exit 1
[ ! -f "$RUN/hold" ] || exit 1
web_listening && exit 0

cd /data/dsh-workspace || exit 1
chmod 600 "$LOG" "$PIDF" 2>/dev/null
printf '=== boot %s ===\n' "$(date)" > "$LOG" || exit 1
setsid /usr/bin/node --max-old-space-size=768 "$DJS" --profile web --host "$HOST" --port "$PORT" --no-open >> "$LOG" 2>&1 < /dev/null 9>&- &
web_pid=$!
printf '%s\n' "$web_pid" > "$PIDF"
echo -1000 > "/proc/$web_pid/oom_score_adj" 2>/dev/null

for i in $(seq 1 60); do
    kill -0 "$web_pid" 2>/dev/null || break
    if [ -f "$RUN/hold" ]; then
        kill "$web_pid" 2>/dev/null
        break
    fi
    if grep -q '^dsh web: http' "$LOG" && web_listening; then
        echo "READY"
        exit 0
    fi
    sleep 1
done
echo "Web service did not become ready" >&2
exit 1
INBOOT

# stop.sh (chroot-inner)
cat > "$DHOME/stop.sh" <<'INSTOP'
#!/bin/sh
RUN=/root/.dsh-run
umask 077
: > "$RUN/hold" || exit 1
for pid in $(pidof node); do
    [ -r "/proc/$pid/cmdline" ] || continue
    case "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" in
        "/usr/bin/node --max-old-space-size=768 /usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js --profile web "*|\
        "node --max-old-space-size=768 /usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js --profile web "*)
            kill "$pid" 2>/dev/null ;;
    esac
done
for i in $(seq 1 10); do
    /usr/bin/node -e "const s=require('net').connect(63615,'127.0.0.1');s.setTimeout(1000);s.on('error',()=>process.exit(0));s.on('connect',()=>process.exit(1));s.on('timeout',()=>process.exit(1));" && exit 0
    sleep 1
done
exit 1
INSTOP

chmod 755 "$DHOME/boot.sh" "$DHOME/stop.sh"

# ==== control.js (Node.js HTTP service on 63616) ====

cat > "$DHOME/control.js" <<'CONTROLJS'
const http = require('node:http');
const net = require('node:net');
const { execFile } = require('node:child_process');
const fs = require('node:fs/promises');
const { promisify } = require('node:util');

const BASE = 'http://127.0.0.1:63615/';
const RUN = '/root/.dsh-run';
const runScript = promisify(execFile);
let changing = false;

async function webLog() {
    try {
        return await fs.readFile(`${RUN}/web.log`, 'utf8');
    } catch (error) {
        if (error.code !== 'ENOENT') throw error;
        return '';
    }
}

function webListening() {
    return new Promise(resolve => {
        const socket = net.connect(63615, '127.0.0.1');
        const finish = running => { socket.destroy(); resolve(running); };
        socket.once('connect', () => finish(true));
        socket.once('error', () => finish(false));
        socket.setTimeout(1000, () => finish(false));
    });
}

async function webStatus() {
    const running = await webListening();
    if (!running) return { running, url: '' };
    const log = await webLog();
    const prefix = `dsh web: ${BASE}`;
    const line = log.split('\n').findLast(entry => entry.startsWith(prefix));
    return { running, url: line ? line.slice('dsh web: '.length).trim() : '' };
}

function json(res, code, body) {
    res.writeHead(code, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify(body));
}

async function handle(req, res, token) {
    if (req.headers['x-dsh-token'] !== token) {
        json(res, 401, { error: 'unauthorized' });
        return;
    }
    if (req.url === '/status' || req.url === '/url') {
        json(res, 200, await webStatus());
        return;
    }
    if (req.url === '/log') {
        const log = (await webLog()).replace(/(\btoken=)[^&\s]+/g, '$1[redacted]');
        res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' });
        res.end(log.slice(-8000));
        return;
    }
    if (req.url !== '/start' && req.url !== '/stop') {
        json(res, 404, { error: 'not found' });
        return;
    }
    if (changing) {
        json(res, 409, { error: 'service operation already in progress' });
        return;
    }
    changing = true;
    const starting = req.url === '/start';
    try {
        if (starting) await fs.rm(`${RUN}/hold`, { force: true });
        await runScript('/bin/sh', [starting ? '/root/boot.sh' : '/root/stop.sh'], { timeout: 80000 });
        const running = await webListening();
        const ok = running === starting;
        json(res, ok ? 200 : 503, { ok, running });
    } catch (error) {
        console.error('[control] service operation failed:', error.code || error.name);
        json(res, 503, { error: starting ? 'Web startup failed' : 'Web shutdown failed' });
    } finally {
        changing = false;
    }
}

async function main() {
    const token = (await fs.readFile(`${RUN}/control.token`, 'utf8')).trim();
    if (!/^[0-9a-f]{32}$/.test(token)) throw new Error('invalid control token');
    const server = http.createServer((req, res) => {
        handle(req, res, token).catch(error => {
            console.error('[control] request failed:', error.code || error.name);
            json(res, 500, { error: 'control service error' });
        });
    });
    await new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(63616, '127.0.0.1', resolve);
    });
    try {
        await fs.writeFile(`${RUN}/control.ready`, String(process.pid), { mode: 0o600 });
    } catch (error) {
        server.close();
        throw error;
    }
    console.log('[control] listening on 63616');
}

main().catch(error => { console.error('[control]', error.message); process.exitCode = 1; });
CONTROLJS

chmod 644 "$DHOME/control.js"

# ==== Finish ====

sh "$BIN/start-control.sh" --restart || die "control service start failed"
rm -f /data/local/tmp/dsh-web.log
chmod 600 "$RUN/web.log" 2>/dev/null || true
rm -f "$RUN/hold"
sh "$BIN/boot.sh" || die "web service start failed"
sh "$BIN/start-watchdog.sh" --restart || warn "watchdog start failed (non-fatal)"
ok "DSH services ready"

echo "__DSH_DONE__ 0"
exit 0
