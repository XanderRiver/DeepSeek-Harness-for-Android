#!/system/bin/sh
T=/data/data/com.termux/files/usr
D=$T/lib/node_modules/@deepseek-ai/dsh/lib/bin.js
echo "== bin.js =="
ls -l "$D" 2>&1
echo "== service.d =="
ls /data/adb/service.d/ 2>&1
echo "== ports =="
for p in 63615 63616; do
  if command -v ss >/dev/null 2>&1; then
    ss -ltn 2>/dev/null | grep ":$p " && echo "port $p LISTEN" || echo "port $p down"
  else
    grep -q ":$(printf '%04X' $p) " /proc/net/tcp 2>/dev/null && echo "port $p LISTEN" || echo "port $p down"
  fi
done
echo "== control =="
curl -s --max-time 5 http://127.0.0.1:63616/status 2>&1
echo
echo "== web =="
curl -s -o /dev/null -w '%{http_code}\n' --max-time 5 http://127.0.0.1:63615/ 2>&1
