#!/system/bin/sh
# 1.0 宿主脚本：启动 DSH web（63615）并确保控制服务（63616）在线。
# 控制服务是启动器唯一通道；缺了它 app 永远显示「未运行」。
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

# 已在线就不动它，否则 /start 走到这里会把正在处理请求的自己杀掉。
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
