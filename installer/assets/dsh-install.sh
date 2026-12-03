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

# 同时写一份到磁盘：万一 App 的 stdout 管道断了，日志还在
TRACE=$TMP/dsh-install.trace
: > "$TRACE" 2>/dev/null
_say()  { echo "$1: $2"; }
_verb() { echo "$1: $2" >> "$TRACE" 2>/dev/null; }
step()  { _say STEP "$*"; }
ok()    { _say OK "$*"; }
warn()  { _say WARN "$*"; }
die()  { _say FAIL "$*"; _say DONE "__DSH_DONE__ 1"; exit 1; }

# 上一次卡住的实例还在的话先清掉，否则它会一直占着挂载点和进程
SELF=$$
for _p in /proc/[0-9]*; do
    _pid=${_p#/proc/}
    [ "$_pid" = "$SELF" ] && continue
    _cmd=$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null)
    case "$_cmd" in
        *dsh-install.sh*) kill -9 "$_pid" 2>/dev/null ;;
    esac
done

# 卡住时靠这份 trace 定位（/data/local/tmp 下 shell 也能读）
: > "$TMP/dsh-install.trace" 2>/dev/null
PS4='+$LINENO '
exec 2>>"$TMP/dsh-install.trace"
set -x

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

# chroot 里的 PATH 不会继承宿主，而宿主是 Android 的 /system/bin；
# 不显式给 PATH，npm 的 #!/usr/bin/env node 会找不到 node，tail 之类也会缺。
crun() {
    $CHROOT "$ROOTFS" /bin/sh -c 'export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; export HOME=/root; export LANG=C.UTF-8; exec "$@"' sh "$@"
}

# ---------- 诊断模式 ----------
# 触碰 /data/local/tmp/dsh-diag-only 后，安装脚本只导出运行时信息就退出，
# 便于在没有 root shell 的环境里排查「web 起不来 / 起完又没了」。
if [ -f "$TMP/dsh-diag-only" ]; then
    step "诊断模式"
    DIAG="$TMP/dsh-diag.txt"
    : > "$DIAG"
    {
        echo "== date =="; date
        echo "== load =="; cat /proc/loadavg 2>&1
        echo "== mem =="; head -5 /proc/meminfo 2>&1
        echo "== ports =="; (netstat -tln 2>/dev/null || true) | grep -E ':6361[56]' || echo none
        echo "== procs =="; (ps -A 2>/dev/null || true) | grep -E 'node|dsh' | head -20
        echo "== mounts =="; (mount 2>/dev/null || true) | grep -E 'dsh-workspace|rootfs/(proc|dev|sys|root)' | head -20
        echo "== df =="; df -h /data 2>/dev/null | tail -2
        echo "== node =="; crun /usr/bin/node -v 2>&1
        echo "== run dir =="; ls -la "$RUN" 2>&1
        echo "== web.log tail =="; tail -150 "$RUN/web.log" 2>&1
        echo "== control.log tail =="; tail -40 "$RUN/control.log" 2>&1
        echo "== boot.txt =="; tail -40 "$TMP/dsh-boot.txt" 2>&1
        echo "== profile =="; ls -la "$DHOME/.dsh/profiles/web" 2>&1
        echo "== chroot dirs =="; crun /bin/sh -c 'ls -ld /run /dev/shm /tmp /root 2>&1' 2>&1
        echo "== write test =="; crun /bin/sh -c 'echo x > /tmp/_w && echo TMP_OK; echo y > /root/_w && echo ROOT_OK; echo z > /dev/shm/_w 2>/dev/null && echo SHM_OK' 2>&1
        echo "== dsh tree =="; ls -lan "$DHOME/.dsh" 2>&1
        echo "== storages =="; ls -lan "$DHOME/.dsh/storages" 2>&1
        echo "== sessions =="; ls -lan "$DHOME/.dsh/sessions" 2>&1 | head -12
        echo "== api probe =="; crun /usr/bin/node -e "fetch('http://127.0.0.1:63615/api').then(r=>console.log('API',r.status)).catch(e=>console.log('APIERR',e.message))" 2>&1
        echo "== fresh instance =="
        $CHROOT "$ROOTFS" /bin/sh -c 'export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; export HOME=/root; export DSH_HOME=/root/.dsh; export DSH_PERMISSION_MODE=danger-full-access; cd /data/dsh-workspace 2>/dev/null || cd /; nohup /usr/bin/node /usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js --profile web --host 127.0.0.1 --port 63617 --no-open > /root/.dsh-run/trial.log 2>&1 &' 2>&1
        sleep 12
        echo "-- trial.log --"; tail -20 "$RUN/trial.log" 2>&1
        echo "-- probe 63617 --"; $CHROOT "$ROOTFS" /usr/bin/node -e "for (const p of ['/api','/']) fetch('http://127.0.0.1:63617'+p).then(r=>console.log(p, r.status)).catch(e=>console.log(p,'ERR',e.message))" 2>&1
        sleep 2
        echo "-- kill trial --"; for p in /proc/[0-9]*; do tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'port 63617' && kill "${p#/proc/}" 2>/dev/null; done; echo done
    } >> "$DIAG" 2>&1
    chmod 666 "$DIAG" 2>/dev/null
    ok "诊断已写入 $DIAG"
    rm -f "$TMP/dsh-diag-only"
    echo "__DSH_DONE__ 0"
    exit 0
fi

step "准备目录"
mkdir -p "$DH" "$DHOME" "$BIN" "$RUN" "$WS" "$ROOTFS"
chmod 755 "$DH" "$DHOME" "$BIN" "$RUN" "$WS"
chmod 755 /data/local 2>/dev/null

# ---------- 挂载 ----------
# 工作区挂载：先清掉历史叠加与自引用软链，再只挂一层。
# 早期版本在 $ROOTFS/workspace 是挂载点时执行 ln -sfn，把 /data/dsh-workspace
# 链接进了它自己；随后 mount --bind 又跟着软链把 $WS 挂到 $WS 上，越积越多。
mount_ws() {
    mkdir -p "$WS" 2>/dev/null
    [ -L "$WS/dsh-workspace" ] && rm -f "$WS/dsh-workspace"
    n=0
    while [ "$n" -lt 300 ] && grep -q " $ROOTFS/data/dsh-workspace " /proc/mounts; do
        umount "$ROOTFS/data/dsh-workspace" 2>/dev/null || break
        n=$((n + 1))
    done
    n=0
    while [ "$n" -lt 300 ] && grep -q " $WS " /proc/mounts; do
        umount "$WS" 2>/dev/null || break
        n=$((n + 1))
    done
    mkdir -p "$ROOTFS/data/dsh-workspace" 2>/dev/null
    if ! grep -q " $ROOTFS/data/dsh-workspace " /proc/mounts; then
        mount --bind "$WS" "$ROOTFS/data/dsh-workspace" 2>/dev/null
    fi
}

mount_all() {
    mkdir -p "$ROOTFS/proc" "$ROOTFS/dev" "$ROOTFS/dev/shm" "$ROOTFS/sys" "$ROOTFS/root" "$ROOTFS/tmp" "$ROOTFS/opt" "$ROOTFS/data/dsh-workspace"

    # node 的部分库（sqlite/worker）会找 /dev/shm，Android 没有这个目录，补一个 tmpfs
    if ! mountpoint -q "$ROOTFS/dev/shm" 2>/dev/null; then
        mount -t tmpfs -o size=64m tmpfs "$ROOTFS/dev/shm" 2>/dev/null
    fi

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
    # /root 也用同样的去重策略：老版本每次修复都无条件 bind，会叠出十几层
    while grep -q " $ROOTFS/root " /proc/mounts 2>/dev/null; do
        umount "$ROOTFS/root" 2>/dev/null || break
    done
    mount --bind "$DHOME" "$ROOTFS/root" 2>/dev/null
    mount_ws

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
if { [ -e "$ROOTFS/bin/sh" ] || [ -L "$ROOTFS/bin/sh" ]; } && [ -f "$ROOTFS/etc/alpine-release" ]; then
    ok "rootfs 已存在（$(cat "$ROOTFS/etc/alpine-release" 2>/dev/null)），跳过下载"
else
    # App 会把安装包内置的 rootfs 释放到这里；系统 shell 里没有 curl/wget，
    # 所以这条路径是常态，联网下载只是兜底。
    SRC=$TMP/alpine-rootfs.tar.gz
    GOT=""
    if [ -f "$SRC" ] && [ "$(wc -c < "$SRC" 2>/dev/null || echo 0)" -gt 2000000 ]; then
        ok "使用内置 rootfs 包（$(wc -c < "$SRC") 字节）"
        GOT="local"
    fi

    if [ -z "$GOT" ]; then
        M1="https://dl-cdn.alpinelinux.org/alpine/v$ALPINE_VER/releases/aarch64/$TARBALL"
        M2="https://mirrors.tuna.tsinghua.edu.cn/alpine/v$ALPINE_VER/releases/aarch64/$TARBALL"
        M3="https://mirrors.aliyun.com/alpine/v$ALPINE_VER/releases/aarch64/$TARBALL"
        DL=""
        if command -v curl >/dev/null 2>&1; then
            DL=curl
        elif command -v wget >/dev/null 2>&1; then
            DL=wget
        elif [ -x /data/adb/ksu/bin/busybox ] && /data/adb/ksu/bin/busybox --list 2>/dev/null | grep -qx wget; then
            DL=/data/adb/ksu/bin/busybox
        fi
        [ -n "$DL" ] || die "系统没有 curl/wget，且安装包未自带 rootfs"

        rm -f "$SRC"
        for u in "$M1" "$M2" "$M3"; do
            echo "  - 尝试 $(echo "$u" | cut -d/ -f3)"
            if [ "$DL" = "curl" ]; then
                curl -4 -sL --retry 2 --connect-timeout 20 --max-time 600 -o "$SRC" "$u" || continue
            elif [ "$DL" = "wget" ]; then
                wget -q -O "$SRC" "$u" || continue
            else
                "$DL" wget -q -O "$SRC" "$u" || continue
            fi
            if [ -s "$SRC" ] && [ "$(wc -c < "$SRC")" -gt 2000000 ]; then
                GOT="$u"
                break
            fi
        done
        [ -n "$GOT" ] || die "rootfs 下载失败，检查网络"
        ok "已下载 $(wc -c < "$SRC") 字节"
    fi

    rm -rf "$ROOTFS"
    mkdir -p "$ROOTFS"
    if ! tar -xzf "$SRC" -C "$ROOTFS" 2>/dev/null; then
        warn "tar -z 解包失败，改用 gzip|tar"
        gzip -dc "$SRC" | tar xf - -C "$ROOTFS" || die "rootfs 解包失败"
    fi
    # Alpine 的 /bin/sh 是指向 /bin/busybox 的绝对软链，用 -f/-x 检查会跟随到宿主根、
    # 必然失败；这里只确认条目本身存在。
    if [ ! -e "$ROOTFS/bin/sh" ] && [ ! -L "$ROOTFS/bin/sh" ]; then
        die "rootfs 解包后缺少 /bin/sh（$ROOTFS 内容：$(ls "$ROOTFS" 2>/dev/null | head -5)）"
    fi
    ok "rootfs 就位（$(ls "$ROOTFS" | wc -l) 个顶层条目）"
fi

mount_all
write_resolv

step "配置软件源"
cat > "$ROOTFS/etc/apk/repositories" <<REPOEOF
https://mirrors.tuna.tsinghua.edu.cn/alpine/v$ALPINE_VER/main
https://mirrors.tuna.tsinghua.edu.cn/alpine/v$ALPINE_VER/community
REPOEOF
if ! crun /sbin/apk update >/dev/null 2>&1; then
    warn "镜像源更新失败，回退官方源"
    cat > "$ROOTFS/etc/apk/repositories" <<REPOEOF
https://dl-cdn.alpinelinux.org/alpine/v$ALPINE_VER/main
https://dl-cdn.alpinelinux.org/alpine/v$ALPINE_VER/community
REPOEOF
fi
ok "软件源已配置"

step "安装 Node.js 与基础工具"
if crun /usr/bin/node -v >/dev/null 2>&1; then
    ok "node 已安装（$(crun /usr/bin/node -v 2>/dev/null)）"
else
    echo "  - apk add nodejs npm git ripgrep（约 30 MB）"
    crun /sbin/apk add --no-cache nodejs npm git ripgrep >/dev/null 2>&1
fi
crun /usr/bin/node -v >/dev/null 2>&1 || {
    warn "node 启动失败，重试一次"
    crun /sbin/apk add --no-cache --force-broken-world nodejs >/dev/null 2>&1
}
NODE_V=$(crun /usr/bin/node -v 2>&1)
[ -n "$NODE_V" ] || die "node 无法运行：$NODE_V"
ok "node $NODE_V"

NPM_V=$(crun /usr/bin/npm -v 2>&1)
[ -n "$NPM_V" ] || die "npm 无法运行"
ok "npm $NPM_V"

step "安装 DSH"
DSH_BIN=/usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js
if crun /bin/sh -c "test -f $DSH_BIN"; then
    ok "DSH 已存在"
else
    # npm 卡住时最需要知道的是「到底谁连不上、报了什麼」，先把两个源探一遍
    cat > "$DHOME/netcheck.js" <<'NETEOF'
const targets = [
  ['npmmirror', 'https://registry.npmmirror.com/@deepseek-ai%2fdsh'],
  ['npmjs', 'https://registry.npmjs.org/@deepseek-ai%2fdsh']
];
(async () => {
  for (const [name, url] of targets) {
    const t = Date.now();
    try {
      const r = await fetch(url, { signal: AbortSignal.timeout(15000) });
      const txt = await r.text();
      console.log(`NET: ${name} ${r.status} ${txt.length}B ${Date.now() - t}ms`);
    } catch (e) {
      console.log(`NET: ${name} 失败 ${e.name} ${String(e.message).slice(0, 90)} ${Date.now() - t}ms`);
    }
  }
})();
NETEOF
    crun /usr/bin/node /root/netcheck.js >>"$TRACE" 2>&1
    # 这个包只有预发布版（0.2.x-rc.x），用 `@*` 这种范围装不上，必须指定版本或 dist-tag。
    # 官方源在这台机器上会一路挂到超时，所以优先 npmmirror；输出一律写文件，界面只留结论。
    NPMOPTS="i -g --prefix /usr --ignore-scripts --no-audit --no-fund --loglevel=error --fetch-timeout=60000 --fetch-retries=2"
    npm_try() {
        crun /bin/sh -c "cd /root && HOME=/root timeout 600 npm $NPMOPTS --registry=$1 $2 > /tmp/npm.log 2>&1" >/dev/null 2>&1
        crun /bin/sh -c "test -f $DSH_BIN" >/dev/null 2>&1
    }
    if npm_try https://registry.npmmirror.com @deepseek-ai/dsh@0.2.2-rc.5; then
        ok "DSH 已安装（npmmirror）"
    elif npm_try https://registry.npmjs.org @deepseek-ai/dsh@latest; then
        ok "DSH 已安装（官方源）"
    else
        crun /bin/sh -c "tail -6 /tmp/npm.log" 2>/dev/null >>"$TRACE"
        die "DSH 下载失败，详细日志见 /data/local/tmp/dsh-install.log"
    fi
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
    # 早期版本把目录名改成了 --workspace--，但会话文件头里记的 cwd 是 /data/dsh-workspace，
    # 身份对不上会抛 corrupt session log，并让 workspaceRegistry 卡在 pending（界面工作区为空）。
    if [ -d "$DHOME/.dsh/sessions/--workspace--" ] && [ ! -d "$DHOME/.dsh/sessions/--data-dsh-workspace--" ]; then
        mv "$DHOME/.dsh/sessions/--workspace--" "$DHOME/.dsh/sessions/--data-dsh-workspace--"
        ok "会话目录还原为 --data-dsh-workspace--"
    fi
    # 不动 storages 里的路径：会话头、workspace 记录都按 /data/dsh-workspace 记身份，改了反而对不上
    find "$DHOME/.dsh/storages" -name '*.json' -type f 2>/dev/null | while read -r jf; do
        sed -i 's#/data/data/com.termux/files/home#/root#g' "$jf"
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

mkdir -p "$ROOTFS/proc" "$ROOTFS/dev" "$ROOTFS/sys" "$ROOTFS/root" "$ROOTFS/opt" "$ROOTFS/data/dsh-workspace"
mountpoint -q "$ROOTFS/proc" 2>/dev/null || { mount --bind /proc "$ROOTFS/proc" 2>/dev/null || mount -t proc proc "$ROOTFS/proc" 2>/dev/null; }
mountpoint -q "$ROOTFS/dev"  2>/dev/null || mount --bind /dev "$ROOTFS/dev" 2>/dev/null
mountpoint -q "$ROOTFS/sys"  2>/dev/null || mount --bind /sys "$ROOTFS/sys" 2>/dev/null
mountpoint -q "$ROOTFS/root" 2>/dev/null || mount --bind "$DHOME" "$ROOTFS/root" 2>/dev/null

# 工作区：目录不在就重建，再清自引用软链与历史叠加，只挂一层
mkdir -p "$WS" 2>/dev/null
[ -L "$WS/dsh-workspace" ] && rm -f "$WS/dsh-workspace"
n=0
while [ "$n" -lt 300 ] && grep -q " $ROOTFS/data/dsh-workspace " /proc/mounts; do
    umount "$ROOTFS/data/dsh-workspace" 2>/dev/null || break
    n=$((n + 1))
done
n=0
while [ "$n" -lt 300 ] && grep -q " $WS " /proc/mounts; do
    umount "$WS" 2>/dev/null || break
    n=$((n + 1))
done
mkdir -p "$ROOTFS/data/dsh-workspace" 2>/dev/null
grep -q " $ROOTFS/data/dsh-workspace " /proc/mounts || mount --bind "$WS" "$ROOTFS/data/dsh-workspace" 2>/dev/null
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

{
    echo "== time =="; date 2>/dev/null
    echo "== DHOME =="; ls -a "$DHOME" 2>&1
    echo "== .dsh =="; ls -a "$DHOME/.dsh" 2>&1
    echo "== storages =="; ls -la "$DHOME/.dsh/storages" 2>&1
    echo "== workspace.json =="; cat "$DHOME/.dsh/storages/workspace.json" 2>&1
    echo "== stray /.dsh =="; ls -a "$ROOTFS/.dsh" 2>&1
    echo "== rootfs/root =="; ls -a "$ROOTFS/root" 2>&1
    echo "== workspace dir =="; ls -a "$ROOTFS/workspace" 2>&1
} > /data/local/tmp/dsh-boot.txt 2>&1
chmod 666 /data/local/tmp/dsh-boot.txt 2>/dev/null

export HOME=/root
export DSH_HOME=/root/.dsh
# 手动/自动拉起都清掉「暂停自动拉起」标记
rm -f "$DHOME/.dsh-run/hold" 2>/dev/null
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
# 用户主动停止：留下 hold 标记，看门狗 5 分钟内不会把它拉起来
mkdir -p "$DH/home/.dsh-run" 2>/dev/null
date +%s > "$DH/home/.dsh-run/hold" 2>/dev/null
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

# 控制服务要鉴权：只有拿到 63616 token 的调用方才能 start/stop。
# token 存在两处——chroot 里自己用，app 私有目录里给启动器读（其他 app 读不到）。
APPFILES=/data/data/com.dsh.launcher/files
CTOK=$(cat "$RUN/control.token" 2>/dev/null)
[ -n "$CTOK" ] || { CTOK=$(tr -dc 'a-f0-9' < /dev/urandom 2>/dev/null | head -c 32); }
echo "$CTOK" > "$RUN/control.token"; chmod 600 "$RUN/control.token" 2>/dev/null
mkdir -p "$APPFILES" 2>/dev/null
echo "$CTOK" > "$APPFILES/control.token" 2>/dev/null
U=$(stat -c %u /data/data/com.dsh.launcher 2>/dev/null)
G=$(stat -c %g /data/data/com.dsh.launcher 2>/dev/null)
[ -n "$U" ] && chown "$U:$G" "$APPFILES/control.token" 2>/dev/null
chmod 600 "$APPFILES/control.token" 2>/dev/null

# HOME 必须显式给出：从 app / service.d 继承到的 HOME 是 /，dsh 会去读 /.dsh
setsid $CHROOT "$ROOTFS" /usr/bin/env -i \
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

# 看门狗：dsh web 被系统杀掉（内存吃紧时很常见）自动拉起，
# 控制服务自己挂了也补一刀；用户主动「停止」后 5 分钟内不打扰。
cat > "$BIN/watchdog.sh" <<'HOSTDOG'
#!/system/bin/sh
DH=/data/local/dsh
DHOME=$DH/home
RUN=$DHOME/.dsh-run
BIN=$DH/bin
mkdir -p "$RUN" 2>/dev/null
# 只看 LISTEN 会漏掉"端口在但服务不接活"的情况，优先真连一次。
alive() {
    if [ -x /system/bin/nc ]; then
        echo -n '' | /system/bin/nc -w 3 127.0.0.1 "$1" >/dev/null 2>&1 && return 0
    fi
    netstat -tln 2>/dev/null | grep 'LISTEN' | grep -q ":$1 " && return 0
    return 1
}

# 端口活着但服务树没挂上时（/api 返回 404）也要重来一次。
api_ok() {
    DH=/data/local/dsh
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
    if ! alive 63615 || ! api_ok; then
        echo "[$(date)] web 掉线或 API 未挂载，重新拉起" >> "$RUN/watchdog.log" 2>&1
        sh "$BIN/boot.sh" >> "$RUN/watchdog.log" 2>&1
    fi
    if ! alive 63616; then
        echo "[$(date)] 控制服务掉线，重新拉起" >> "$RUN/watchdog.log" 2>&1
        sh "$BIN/start-control.sh" >> "$RUN/watchdog.log" 2>&1
    fi
done
HOSTDOG

cat > "$BIN/start-watchdog.sh" <<'HOSTDOGSTART'
#!/system/bin/sh
BIN=/data/local/dsh/bin
# 用 /proc 精确判断，避免把 grep 自己算成已在运行（开机自启时踩过这个坑）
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

# 现在网上有 host 断网的情况：dsh 启动时会去拉模型列表，没有超时就会永久挂住，
# 整个进程停在半初始化（/api 404、页面 "Failed to fetch"）。这里给响应头加超时。
cat > "$DHOME/netguard.cjs" <<'NETGUARD'
const orig = globalThis.fetch;
if (typeof orig === 'function') {
  globalThis.fetch = function (input, init) {
    const opts = Object.assign({}, init || {});
    let timer = null;
    if (!opts.signal) {
      const ctrl = new AbortController();
      opts.signal = ctrl.signal;
      timer = setTimeout(function () {
        try { ctrl.abort(new Error('dsh: fetch timeout')); } catch (e) {}
      }, 20000);
    }
    const p = orig.call(this, input, opts);
    if (timer) {
      const done = function () { clearTimeout(timer); };
      p.then(done, done);
    }
    return p;
  };
}
NETGUARD
chmod 644 "$DHOME/netguard.cjs"
chmod 755 "$BIN/boot.sh" "$BIN/stop.sh" "$BIN/start-control.sh" "$BIN/watchdog.sh" "$BIN/start-watchdog.sh"

# chroot 内：启动 / 停止
cat > "$DHOME/boot.sh" <<'INBOOT'
#!/bin/sh
# 从 /data/adb/service.d 拉起时继承的是 init 的 HOME=/，
# 不显式指定的话 dsh 会去读 /.dsh，界面就成了「工作区为空」。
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
# 老版本不限堆，长时间跑会把设备内存吃满被 lmkd 干掉；限一下最稳。
# 外面套一层 sh，进程死掉时把退出码写进日志，方便下次定位是不是被信号带走。
$LAUNCH /bin/sh -c "/usr/bin/node --require /root/netguard.cjs --max-old-space-size=768 '$DJS' --profile web --host '$HOST' --port '$PORT' --no-open; echo \"[WEBEXIT] \$(date +%H:%M:%S) code=\$?\" >> '$LOG'" >> "$LOG" 2>&1 < /dev/null &
echo $! > "$PIDF"
# 内存紧张时 lmkd 会挑大个子开刀；-1000 让它优先杀别人
sleep 1
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'dsh/lib/bin.js' && echo -1000 > "$p/oom_score_adj" 2>/dev/null
done

# 控制服务（启动器唯一通道 63616）：不在线就顺手拉起。
# 已经在跑时绝不能重启它——从控制服务发起的 /start 会把正在处理请求的自己杀掉。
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

i=0
while [ $i -lt 60 ]; do
    if /usr/bin/node -e "const n=require('net');const s=n.connect($PORT,'$HOST');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
        # 端口起来不等于服务树正常：插件初始化失败时 /api 会返回 404（正常应是 401）。
        # 这种情况只能重启一次，否则页面会一直 "Failed to fetch"。
        api_ok() {
            /usr/bin/node -e "fetch('http://127.0.0.1:$PORT/api').then(r=>process.exit(r.status===404?1:0)).catch(()=>process.exit(1))" 2>/dev/null
        }
        api_ok
        A=$?
        if [ $A -ne 0 ]; then
            for p in /proc/[0-9]*; do
                [ -r "$p/cmdline" ] || continue
                tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q 'dsh/lib/bin.js' && kill "${p#/proc/}" 2>/dev/null
            done
            sleep 2
            $LAUNCH /bin/sh -c "/usr/bin/node --require /root/netguard.cjs --max-old-space-size=768 '$DJS' --profile web --host '$HOST' --port '$PORT' --no-open; echo \"[WEBEXIT] \$(date +%H:%M:%S) code=\$?\" >> '$LOG'" >> "$LOG" 2>&1 < /dev/null &
            i=0
            while [ $i -lt 45 ]; do
                sleep 1
                api_ok && break
                i=$((i + 1))
            done
            echo "API-RESTARTED"
        fi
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
// 63616 只绑 loopback，但设备上任何 app 都能访问 loopback，所以再要一个共享 token。
// 优先用启动器注入的环境变量，其次读 host 写好的文件（chroot 内 boot.sh 直接拉起时走这条）。
const TOKEN = (() => {
  if (process.env.DSH_CTL_TOKEN) return process.env.DSH_CTL_TOKEN.trim();
  try { return fs.readFileSync(RUN + '/control.token', 'utf8').trim(); } catch (e) { return ''; }
})();

function readUrl() {
  try {
    const txt = fs.readFileSync(LOG, 'utf8');
    const m = txt.match(/http:\/\/[^\s"']+/g);
    return m ? m[m.length - 1] : '';
  } catch (e) { return ''; }
}

function run(script, args, cb) {
  execFile('/bin/sh', [script].concat(args || []), { timeout: 180000, env: Object.assign({}, process.env, { HOME: '/root', DSH_HOME: '/root/.dsh' }) }, (err, stdout, stderr) => {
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

// 端口探测偶尔会因为连接队列/服务忙而误判，这里再看一眼进程表兜底。
function procAlive() {
  try {
    const pids = fs.readdirSync('/proc').filter((x) => /^\d+$/.test(x));
    for (const p of pids) {
      try {
        const c = fs.readFileSync('/proc/' + p + '/cmdline', 'utf8');
        if (c.indexOf('dsh/lib/bin.js') >= 0) return true;
      } catch (e) {}
    }
  } catch (e) {}
  return false;
}

const server = http.createServer((req, res) => {
  const path = (req.url || '').split('?')[0];
  const send = (code, obj) => {
    const body = JSON.stringify(obj);
    res.writeHead(code, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) });
    res.end(body);
  };
  const need = TOKEN;
  if (need && req.headers['x-dsh-token'] !== need) return send(401, { error: 'unauthorized' });
  if (path === '/ping') return send(200, { pong: true, pid: process.pid });
  if (path === '/url') return send(200, { url: readUrl() });
  if (path === '/status') {
    return portOpen(WEB_PORT, (up) => {
      // 探测失败但进程还在（服务忙/连接队列满）时也算运行中，避免启动器误报未运行。
      const alive = up || procAlive();
      send(200, { running: alive, port: WEB_PORT, url: alive ? readUrl() : '', probe: up });
    });
  }
  if (path === '/start') {
    return run(BOOT, [], (err, out) => send(200, { ok: !err, output: out.slice(-4000), url: readUrl() }));
  }
  if (path === '/stop') {
    return run(STOP, [], (err, out) => send(200, { ok: !err, output: out.slice(-2000) }));
  }
  if (path === '/diag') {
    const fs = require('fs');
    const q = new URL(req.url || '/', 'http://127.0.0.1');
    const readPath = q.searchParams.get('read');
    if (readPath) {
      const ok = readPath.indexOf('/root/.dsh') === 0 || readPath.indexOf('/root/.dsh-run') === 0 || readPath.indexOf('/data/dsh-workspace') === 0;
      if (!ok) return send(403, { error: 'path not allowed' });
      try { return send(200, { path: readPath, text: fs.readFileSync(readPath, 'utf8').slice(-8000) }); }
      catch (e) { return send(200, { path: readPath, error: e.message }); }
    }
    const listPath = q.searchParams.get('ls');
    if (listPath) {
      const ok = listPath.indexOf('/root/.dsh') === 0 || listPath.indexOf('/root/.dsh-run') === 0 || listPath.indexOf('/data/dsh-workspace') === 0;
      if (!ok) return send(403, { error: 'path not allowed' });
      try { return send(200, { path: listPath, entries: fs.readdirSync(listPath) }); }
      catch (e) { return send(200, { path: listPath, error: e.message }); }
    }
    const look = (p) => {
      try {
        const st = fs.statSync(p);
        let json = '';
        try { json = fs.readFileSync(p + '/storages/workspace.json', 'utf8').slice(0, 1200); } catch (e) { json = 'ERR ' + e.message; }
        return { path: p, mtime: st.mtime.toISOString(), owner: st.uid + ':' + st.gid, workspace: json };
      } catch (e) { return { path: p, error: e.message }; }
    };
    return send(200, {
      home: process.env.HOME || '',
      dshHome: process.env.DSH_HOME || '',
      cwd: process.cwd(),
      pid: process.pid,
      candidates: [look('/root/.dsh'), look('/.dsh')]
    });
  }
  send(404, { error: 'not found' });
});

server.listen(PORT, '127.0.0.1', () => console.log('control listening on ' + PORT));
CTLEOF
ok "控制服务已写入"

step "生成 profile 与完整权限 patch"
crun /bin/sh -c \
    "mkdir -p /root/.dsh/profiles/web && cd /data/dsh-workspace && HOME=/root DSH_HOME=/root/.dsh DSH_PERMISSION_MODE=danger-full-access /usr/bin/node /usr/lib/node_modules/@deepseek-ai/dsh/lib/bin.js --profile web --dump-config </dev/null >/dev/null 2>&1"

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

step "准备工作区"
mkdir -p /data/dsh-workspace 2>/dev/null || crun /bin/sh -c "mkdir -p /data/dsh-workspace"
# 早期版本把会话目录改名成 --workspace--，会话头里的 cwd 仍是 /data/dsh-workspace，必须还原
if [ -d "$DHOME/.dsh/sessions/--workspace--" ] && [ ! -d "$DHOME/.dsh/sessions/--data-dsh-workspace--" ]; then
    mv "$DHOME/.dsh/sessions/--workspace--" "$DHOME/.dsh/sessions/--data-dsh-workspace--" && ok "会话目录已还原"
fi
# 清掉历史版本在 HOME=/ 时留下的游离配置目录（真正的数据在 /root/.dsh）
if [ -d "$ROOTFS/.dsh" ]; then rm -rf "$ROOTFS/.dsh"; ok "已清理 /.dsh 残留"; fi
ok "工作区目录 /data/dsh-workspace 就绪"
{ echo "== $WS =="; ls -la "$WS" 2>&1 | head -60; echo "== mounts =="; mount | grep -c dsh-workspace; } > "$TMP/dsh-ws.txt" 2>&1
chmod 666 "$TMP/dsh-ws.txt" 2>/dev/null
# 登记默认工作区：路径必须与会话日志头里的 cwd 一致（/data/dsh-workspace），
# 否则 workspaceRegistry 会因身份不符卡在 pending，界面就是「选择一个工作区开始」。
if crun /usr/bin/node -e 'const fs=require("fs"),crypto=require("crypto");const dir="/root/.dsh/storages";fs.mkdirSync(dir,{recursive:true});const f=dir+"/workspace.json";const P="/data/dsh-workspace";let j;try{j=JSON.parse(fs.readFileSync(f,"utf8"))}catch(e){j={}}j.unit=j.unit||{name:"workspace",version:2};j.global=j.global||{};j.tables=j.tables||{};j.tables.workspaces=j.tables.workspaces||{};j.global.initialized=true;j.global.workspaceIds=j.global.workspaceIds||[];j.global.archivedSessionIds=j.global.archivedSessionIds||[];j.global.pinnedSessionIds=j.global.pinnedSessionIds||[];const ws=j.tables.workspaces;let id=Object.keys(ws).find(function(k){return ws[k]&&ws[k].path===P});if(!id){id=Object.keys(ws).find(function(k){return ws[k]&&ws[k].path==="/workspace"})}if(id){ws[id].path=P;if(!ws[id].sessionIds)ws[id].sessionIds=[]}else{id=crypto.randomUUID();ws[id]={path:P,title:"dsh-workspace",sessionIds:[],createdAt:new Date().toISOString(),updatedAt:new Date().toISOString()}}if(j.global.workspaceIds.indexOf(id)<0)j.global.workspaceIds.push(id);j.global.defaultWorkspaceId=id;fs.writeFileSync(f,JSON.stringify(j,null,2));console.log("WORKSPACE_READY "+P)' >/dev/null 2>&1; then
    ok "工作区已登记为默认（/data/dsh-workspace）"
else
    warn "工作区登记失败，首次打开界面时请手动选择目录"
fi
step "写入开机自启"
mkdir -p /data/adb/service.d
cat > /data/adb/service.d/50-dsh.sh <<ATSEOF
#!/system/bin/sh
sleep 25
sh $BIN/start-control.sh
sh $BIN/boot.sh
sh $BIN/start-watchdog.sh
ATSEOF
chmod 755 /data/adb/service.d/50-dsh.sh
rm -f /data/adb/service.d/99-dsh-web.sh
ok "自启已写入"

step "启动服务"
# 历史版本可能把 .dsh 下的目录 chown 成了别的 app uid，统一收回 root，避免偶发写失败。
chown -R 0:0 "$DHOME/.dsh" 2>/dev/null
chmod 700 "$DHOME/.dsh/sessions" 2>/dev/null
sh "$BIN/start-control.sh"
sh "$BIN/boot.sh" 2>&1 | tail -6
sh "$BIN/start-watchdog.sh"

step "校验"
if crun /usr/bin/node -e "const n=require('net');const s=n.connect(63615,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
    ok "DSH web 正在监听 63615"
else
    warn "DSH web 未监听，末尾附 web.log"
    tail -40 "$RUN/web.log" 2>&1 | sed 's/^/  | /'
fi

chmod 666 "$RUN"/* 2>/dev/null

# 诊断快照：写到独立文件，不污染界面日志
ST=$TMP/dsh-state.txt
{
    echo "== sessions ==";  ls -1 "$DHOME/.dsh/sessions" 2>&1
    echo "== sessions tree =="; find "$DHOME/.dsh/sessions" -maxdepth 3 2>&1 | head -40
    echo "== storages =="; ls -l "$DHOME/.dsh/storages" 2>&1
    echo "== workspace.json =="; cat "$DHOME/.dsh/storages/workspace.json" 2>&1
    echo "== termux dsh =="; cat /data/data/com.termux/files/usr/lib/node_modules/@deepseek-ai/dsh/package.json 2>&1 | head -6
    echo "== chroot dsh =="; cat "$ROOTFS/usr/lib/node_modules/@deepseek-ai/dsh/package.json" 2>&1 | head -6
} > "$ST" 2>&1
chmod 666 "$ST" 2>/dev/null

_say DONE "__DSH_DONE__ 0"
