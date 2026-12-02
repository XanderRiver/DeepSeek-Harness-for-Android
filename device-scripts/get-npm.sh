#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T HOME=/data/data/com.termux/files/home PATH=$T/bin:/system/bin LD_LIBRARY_PATH=$T/lib
IDX=/data/local/tmp/Packages.new
MIRROR="https://packages-cf.termux.dev/apt/termux-main"
DL=/data/local/tmp/debs

getfield() {
  awk -v want="$1" -v f="$2" '
    BEGIN{RS="";FS="\n"}
    { pkg="";
      for(i=1;i<=NF;i++){ if($i ~ "^Package: "){ pkg=substr($i,10) } }
      if(pkg==want){ for(i=1;i<=NF;i++){ if(index($i, f ": ")==1){ print substr($i, length(f)+3); exit } } } }' "$IDX"
}

echo "===== nodejs-lts 装了哪些 bin ====="
"$T/bin/dpkg" -L nodejs-lts 2>/dev/null | grep -E '/(bin|lib)/' | head -20

echo
echo "===== 索引里带 npm 的包 ====="
grep -B8 '^Filename:.*npm' "$IDX" 2>/dev/null | grep '^Package:' | sort -u | head
echo "-- 精确找 Package: npm --"
awk 'BEGIN{RS="";FS="\n"}{for(i=1;i<=NF;i++){if($i=="Package: npm"){print;print "---"}}}' "$IDX" | head -20

echo
echo "===== 所有含 npm 关键字的包名 ====="
grep '^Package:' "$IDX" | awk '{print $2}' | grep -i npm | head

echo
echo "===== 直接装 npm 包（若有）====="
fn=$(getfield npm Filename)
if [ -n "$fn" ]; then
  base=$(basename "$fn")
  cd "$DL"
  curl -4 -sL -m 180 -o "$base" "$MIRROR/$fn"
  echo "$base = $(stat -c %s "$base") bytes"
  "$T/bin/dpkg" -i "$DL/$base" 2>&1 | tail -5
else
  echo "索引里没有独立 npm 包"
fi

echo
echo "===== corepack ====="
ls -l "$T/bin/corepack" 2>&1
"$T/bin/corepack" --version 2>&1 | head -2

echo
echo "===== chown ====="
chown -R 10406:10406 "$T" 2>/dev/null
echo "===== done ====="
