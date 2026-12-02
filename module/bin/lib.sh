# dsh-skip-sensitive: 模块运行在 Android 根命名空间，/system /data/adb 等是设备绝对路径，非本机路径

MODDIR=/data/adb/modules/dsh-system
UPPER=$MODDIR/upper
WHITE=$MODDIR/whiteout
OVL=$MODDIR/ovl
MARK=$MODDIR/state
LOG=$MODDIR/dsh-sys.log

enc() { printf '%s' "$1" | tr '/' '%'; }

list_targets() {
    {
        [ -d "$UPPER" ] && cd "$UPPER" 2>/dev/null && find . -type f 2>/dev/null | sed 's#^\.##'
        [ -d "$WHITE" ] && cd "$WHITE" 2>/dev/null && find . -type f 2>/dev/null | sed 's#^\.##'
    } | sort -u
}

list_parents() {
    list_targets | while read -r t; do
        [ -n "$t" ] && dirname "$t"
    done | sort -u
}

is_ours() {
    grep -q "overlay $1 " /proc/mounts 2>/dev/null
}

unapply_one() {
    p=$1
    i=0
    while is_ours "$p" && [ $i -lt 3 ]; do
        umount "$p" 2>/dev/null || umount -l "$p" 2>/dev/null
        i=$((i + 1))
    done
}

apply_one_dir() {
    parent=$1
    [ -d "$parent" ] || return 0
    key=$(enc "$parent")
    up=$OVL/$key/upper
    wk=$OVL/$key/work
    rm -rf "$up" "$wk"
    mkdir -p "$up" "$wk"

    changed=0
    if [ -d "$UPPER$parent" ]; then
        changed=1
        find "$UPPER$parent" -type f 2>/dev/null | while read -r f; do
            rel=${f#"$UPPER$parent"/}
            mkdir -p "$up/$(dirname "$rel")"
            cp -f "$f" "$up/$rel" 2>/dev/null
        done
    fi
    if [ -d "$WHITE$parent" ]; then
        find "$WHITE$parent" -type f 2>/dev/null | while read -r f; do
            rel=${f#"$WHITE$parent"/}
            mkdir -p "$up/$(dirname "$rel")"
            rm -rf "$up/$rel"
            mknod "$up/$rel" c 0 0 2>/dev/null
        done
    fi

    [ $changed -eq 1 ] || return 0

    unapply_one "$parent"

    opts="lowerdir=$parent,upperdir=$up,workdir=$wk"
    # 可选：/data/adb/modules/dsh-system/context 写一行 SELinux 上下文，
    # overlayfs 会给上层文件统一打这个标签（否则新文件带的是 /data 的 app_data_file）
    ctx=""
    if [ -f "$MODDIR/context" ]; then
        ctx=$(head -1 "$MODDIR/context" 2>/dev/null | tr -d ' \r')
    fi

    if [ -n "$ctx" ] && mount -t overlay overlay -o "$opts,context=$ctx" "$parent" 2>>"$LOG"; then
        echo "overlay $parent ctx=$ctx" >> "$MARK"
        return 0
    fi
    if mount -t overlay overlay -o "$opts" "$parent" 2>>"$LOG"; then
        echo "overlay $parent" >> "$MARK"
        return 0
    fi

    # 内核不支持 overlayfs：退化为 bind，只能覆盖已存在的文件
    echo "WARN overlay 不可用，退化为 bind: $parent" >> "$LOG"
    if [ -d "$UPPER$parent" ]; then
        find "$UPPER$parent" -type f 2>/dev/null | while read -r f; do
            tgt=$parent/${f#"$UPPER$parent"/}
            [ -e "$tgt" ] && mount --bind "$f" "$tgt" 2>>"$LOG" && echo "bind $tgt" >> "$MARK"
        done
    fi
}

apply_all() {
    : > "$MARK"
    list_parents | while read -r p; do
        [ -n "$p" ] && apply_one_dir "$p"
    done
    echo "applied $(date '+%F %T')" >> "$MARK"
    echo "applied $(date '+%F %T')" >> "$LOG"
}

unapply_all() {
    [ -f "$MARK" ] || return 0
    grep '^overlay \|^bind ' "$MARK" 2>/dev/null | awk '{print $2}' | sort -r | while read -r t; do
        [ -n "$t" ] || continue
        i=0
        while mountpoint -q "$t" 2>/dev/null && [ $i -lt 3 ]; do
            umount "$t" 2>/dev/null || umount -l "$t" 2>/dev/null
            i=$((i + 1))
        done
    done
    : > "$MARK"
}
