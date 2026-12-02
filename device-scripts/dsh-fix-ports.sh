#!/system/bin/sh
# 修 1.0 的端口分工问题：
#   dsh-start / dsh-web-boot.sh 只拉 web(63615)，控制服务(63616) 只有开机脚本会拉，
#   所以任何非开机路径启动 DSH 后，启动器都看不到。
# 本脚本：重写两个宿主脚本、补齐开机自启、立刻把控制服务拉起来。
# 用法（Termux 里）：su -c 'sh /data/local/tmp/dsh-fix-ports.sh'

set -u
T=/data/data/com.termux/files/usr
H=/data/data/com.termux/files/home
TS=$(date +%s)

say() { echo "$*"; }

[ "$(id -u)" = 0 ] || { say "需要 root：su -c 'sh $0'"; exit 1; }
[ -x "$T/bin/node" ] || { say "找不到 $T/bin/node，Termux 环境不完整"; exit 1; }

say "== 备份 =="
for f in /data/local/tmp/dsh-web-boot.sh /data/local/tmp/dsh-web-stop.sh; do
    if [ -f "$f" ]; then
        cp -f "$f" "$f.bak.$TS" && say "  $f -> $f.bak.$TS"
    fi
done

say "== 重写 dsh-web-boot.sh =="
cat > /data/local/tmp/dsh-web-boot.sh <<'BOOT'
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

# 控制服务是启动器唯一通道（63616）：已在线就不动它，
# 否则 /start 走到这里会把正在处理请求的自己杀掉。
if ! netstat -tln 2>/dev/null | grep -q ':63616 '; then
  [ -x /data/local/tmp/start-control.sh ] && sh /data/local/tmp/start-control.sh >/dev/null 2>&1
fi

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
BOOT
chmod 755 /data/local/tmp/dsh-web-boot.sh
say "  ok"

say "== 重写 dsh-web-stop.sh =="
cat > /data/local/tmp/dsh-web-stop.sh <<'STOP'
#!/system/bin/sh
T=/data/data/com.termux/files/usr
export HOME=/data/data/com.termux/files/home
PIDF=$HOME/.dsh-run/web.pid
if [ -f "$PIDF" ]; then
  OLD=$(cat "$PIDF" 2>/dev/null)
  [ -n "$OLD" ] && kill "$OLD" 2>/dev/null
fi
pkill -f 'dsh/lib/bin.js' 2>/dev/null
pkill -f 'dsh-control.js' 2>/dev/null
rm -f "$PIDF" "$HOME/.dsh-run/control.pid"
echo "STOPPED"
STOP
chmod 755 /data/local/tmp/dsh-web-stop.sh
say "  ok"

say "== 开机自启 =="
SD=/data/adb/service.d/50-dsh.sh
mkdir -p /data/adb/service.d 2>/dev/null
if [ ! -f "$SD" ]; then
    cat > "$SD" <<'AUTO'
#!/system/bin/sh
sleep 25
sh /data/local/tmp/start-control.sh >/dev/null 2>&1
sh /data/local/tmp/dsh-web-boot.sh 63615 127.0.0.1 >/dev/null 2>&1
AUTO
    chmod 755 "$SD"
    say "  已创建 $SD"
else
    if grep -q 'start-control' "$SD"; then
        say "  $SD 已包含 start-control"
    else
        cp -f "$SD" "$SD.bak.$TS"
        awk 'NR==1{print; print "sh /data/local/tmp/start-control.sh >/dev/null 2>&1"; next} {print}' "$SD" > "$SD.new"
        mv -f "$SD.new" "$SD"
        chmod 755 "$SD"
        say "  已给 $SD 补上 start-control"
    fi
fi

say "== 拉起控制服务 =="
if netstat -tln 2>/dev/null | grep -q ':63616 '; then
    say "  63616 已在监听"
else
    sh /data/local/tmp/start-control.sh
    sleep 1
fi

say "== 结果 =="
netstat -tln 2>/dev/null | grep -E ':(63615|63616) ' || say "  两个端口都没监听，先跑一次 dsh-start"
