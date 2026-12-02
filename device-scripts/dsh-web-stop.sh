#!/system/bin/sh
# 1.0 宿主脚本：停 web（63615）与控制服务（63616）。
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
