#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T
export HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp

echo "===== 检查 su 链路 ====="
ls -l /system/bin/su 2>&1
ls -l "$T/bin/su" 2>&1
echo "-- tsu 的 su 内容 --"
head -20 "$T/bin/su" 2>/dev/null
echo "-- tsu 的 sudo 内容 --"
head -20 "$T/bin/sudo" 2>/dev/null

echo
echo "===== 重写 dsh-start（多级 su 回退）====="
cat > "$T/bin/dsh-start" <<'L1'
#!/data/data/com.termux/files/usr/bin/bash
# dsh-start [port] [host] —— 普通身份调用，内部提权
PORT=${1:-63615}
HOST=${2:-127.0.0.1}
CMD="sh /data/local/tmp/dsh-web-boot.sh $PORT $HOST"

if [ -x /system/bin/su ]; then
  exec /system/bin/su -c "$CMD"
fi
if command -v sudo >/dev/null 2>&1; then
  exec sudo -E sh /data/local/tmp/dsh-web-boot.sh "$PORT" "$HOST"
fi
exec su -c "$CMD"
L1

cat > "$T/bin/dsh-stop" <<'L2'
#!/data/data/com.termux/files/usr/bin/bash
if [ -x /system/bin/su ]; then
  exec /system/bin/su -c "sh /data/local/tmp/dsh-web-stop.sh"
fi
if command -v sudo >/dev/null 2>&1; then
  exec sudo -E sh /data/local/tmp/dsh-web-stop.sh
fi
exec su -c "sh /data/local/tmp/dsh-web-stop.sh"
L2

chmod 755 "$T/bin/dsh-start" "$T/bin/dsh-stop"
chown 10406:10406 "$T/bin/dsh-start" "$T/bin/dsh-stop" 2>/dev/null

echo "--- dsh-start ---"
cat "$T/bin/dsh-start"
echo "--- dsh-stop ---"
cat "$T/bin/dsh-stop"

echo
echo "===== 用 root 侧脚本重启服务 ====="
sh /data/local/tmp/dsh-web-stop.sh
sleep 2
sh /data/local/tmp/dsh-web-boot.sh 63615 127.0.0.1

echo
echo "===== 运行目录 ====="
ls -la "$HOME/.dsh-run"

echo
echo "===== done ====="
