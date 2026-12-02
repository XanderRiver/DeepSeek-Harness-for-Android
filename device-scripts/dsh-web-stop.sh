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
