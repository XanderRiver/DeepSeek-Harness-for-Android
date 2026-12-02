#!/system/bin/sh
echo "== listening 63615/63616 =="
ss -ltnp 2>/dev/null | grep -E '6361[56]'
echo "== node procs =="
ps -A -o PID,ARGS 2>/dev/null | grep -i '[n]ode'
echo "== tcp entries =="
grep -i 'F87F\|F880' /proc/net/tcp 2>/dev/null
