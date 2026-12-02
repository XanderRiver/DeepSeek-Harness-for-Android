#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp
export DEBIAN_FRONTEND=noninteractive

MIRROR="https://packages-cf.termux.dev/apt/termux-main"
IDX=/data/local/tmp/Packages.new
DL=/data/local/tmp/debs

getfield() {
  awk -v want="$1" -v f="$2" '
    BEGIN{RS="";FS="\n"}
    { pkg="";
      for(i=1;i<=NF;i++){ if($i ~ "^Package: "){ pkg=substr($i,10) } }
      if(pkg==want){ for(i=1;i<=NF;i++){ if(index($i, f ": ")==1){ print substr($i, length(f)+3); exit } } } }' "$IDX"
}

echo "===== 当前 libc++ 情况 ====="
"$T/bin/dpkg" -l 2>/dev/null | grep -E 'libc\+\+|libcxx' 
echo "libc++_shared.so 符号检查:"
"$T/bin/dpkg" -L libc++ 2>/dev/null | head -5

echo
echo "===== 索引里 libc++ 的最新版 ====="
getfield libc++ Version
getfield libc++ Filename
getfield libc++ Replaces
getfield libc++ Breaks

echo
echo "===== 下载并升级 libc++ ====="
fn=$(getfield libc++ Filename)
base=$(basename "$fn")
cd "$DL" || exit 1
curl -4 -sL -m 180 -o "$base" "$MIRROR/$fn"
echo "$base = $(stat -c %s "$base" 2>/dev/null) bytes"
"$T/bin/dpkg" -i "$DL/$base" 2>&1 | grep -viE '^(Selecting|Preparing|Unpacking|Setting up|Processing|Reading database)' | head -8

echo
echo "===== node 依赖的其它库是否有新版 ====="
for p in openssl zlib c-ares libandroid-support; do
  cur=$("$T/bin/dpkg" -s "$p" 2>/dev/null | awk '/^Version:/{print $2}')
  new=$(getfield "$p" Version)
  printf '  %-20s 当前=%-12s 最新=%s\n' "$p" "${cur:-未装}" "${new:-?}"
done

echo
echo "===== 升级这些库 ====="
for p in openssl zlib c-ares libandroid-support; do
  fn=$(getfield "$p" Filename)
  [ -z "$fn" ] && continue
  base=$(basename "$fn")
  curl -4 -sL -m 180 -o "$DL/$base" "$MIRROR/$fn" 2>/dev/null
  s=$(stat -c %s "$DL/$base" 2>/dev/null)
  [ "$s" -gt 5000 ] 2>/dev/null || { echo "  跳过 $p"; continue; }
  echo "-- $p"
  "$T/bin/dpkg" -i "$DL/$base" 2>&1 | grep -viE '^(Selecting|Preparing|Unpacking|Setting up|Processing|Reading database)' | head -4
done

echo
echo "===== chown + 验证 ====="
chown -R 10406:10406 "$T" 2>/dev/null
"$T/bin/node" -v 2>&1
echo "-- npm 位置 --"
ls -l "$T/bin/npm" 2>&1
ls -d "$T/lib/node_modules/npm" 2>&1
"$T/bin/npm" -v 2>&1 | head -3
echo "===== done ====="
