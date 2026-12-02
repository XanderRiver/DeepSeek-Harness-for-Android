#!/system/bin/sh
# 在 root 侧重建启动器：运行目录搬到 $HOME/.dsh-run，避免 /data/local/tmp 权限问题
T=/data/data/com.termux/files/usr
export PREFIX=$T
export HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp

echo "===== root 侧启动脚本 ====="
cat > /data/local/tmp/dsh-web-boot.sh <<'BOOT'
#!/system/bin/sh
# root 执行：启动 DSH web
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
chown -R 10406:10406 "$RUN" /data/dsh-workspace 2>/dev/null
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
while [ $i -lt 45 ]; do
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
rm -f "$PIDF"
echo "STOPPED"
STOP

chmod 755 /data/local/tmp/dsh-web-boot.sh /data/local/tmp/dsh-web-stop.sh

echo
echo "===== Termux 侧三个命令 ====="
cat > "$T/bin/dsh-start" <<'L1'
#!/data/data/com.termux/files/usr/bin/bash
# dsh-start [port] [host] —— 普通身份调用，内部 su 提权
PORT=${1:-63615}
HOST=${2:-127.0.0.1}
exec su -c "sh /data/local/tmp/dsh-web-boot.sh $PORT $HOST"
L1

cat > "$T/bin/dsh-stop" <<'L2'
#!/data/data/com.termux/files/usr/bin/bash
exec su -c "sh /data/local/tmp/dsh-web-stop.sh"
L2

cat > "$T/bin/dsh-status" <<'L3'
#!/data/data/com.termux/files/usr/bin/bash
# dsh-status [port] —— 用端口探测，不需要 root 权限
T=/data/data/com.termux/files/usr
PORT=${1:-63615}
RUN=$HOME/.dsh-run
if "$T/bin/node" -e "const n=require('net');const s=n.connect($PORT,'127.0.0.1');s.on('connect',()=>{s.end();process.exit(0)});s.on('error',()=>process.exit(1));" 2>/dev/null; then
  echo "运行中（端口 $PORT 可连）"
  URL=$(grep -o 'http://[^ ]*' "$RUN/web.log" 2>/dev/null | tail -1)
  if [ -n "$URL" ]; then
    echo "$URL"
  else
    echo "（日志里没有 URL，用 su -c 'cat $RUN/web.log' 查看）"
  fi
else
  echo "未运行（端口 $PORT 无响应）"
  [ -f "$RUN/web.log" ] && { echo "--- 日志尾 ---"; tail -8 "$RUN/web.log"; }
fi
L3

chmod 755 "$T/bin/dsh-start" "$T/bin/dsh-stop" "$T/bin/dsh-status"
chown 10406:10406 "$T/bin/dsh-start" "$T/bin/dsh-stop" "$T/bin/dsh-status" 2>/dev/null

echo
echo "===== 迁移旧日志 ====="
mkdir -p "$HOME/.dsh-run"
[ -f /data/local/tmp/dsh-web.log ] && cp -f /data/local/tmp/dsh-web.log "$HOME/.dsh-run/web.log" 2>/dev/null
chown -R 10406:10406 "$HOME/.dsh-run" 2>/dev/null
chmod 666 "$HOME/.dsh-run"/* 2>/dev/null
ls -la "$HOME/.dsh-run"

echo
echo "===== 权限确认 ====="
ls -l "$T/bin/dsh-start" "$T/bin/dsh-stop" "$T/bin/dsh-status"

echo
echo "===== done ====="
