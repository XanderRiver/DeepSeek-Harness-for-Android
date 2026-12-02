#!/system/bin/sh
T=/data/data/com.termux/files/usr
H=/data/data/com.termux/files/home
echo "== 残留检查 =="
for p in "$T/lib/node_modules/@deepseek-ai/dsh" "$T/bin/dsh" "$T/bin/dsh-start" \
         "$H/.dsh" "$H/.dsh-run" /data/dsh-workspace /data/adb/service.d/50-dsh.sh \
         /data/local/tmp/dsh-control.js /data/local/tmp/dsh-web-boot.sh \
         /data/local/tmp/debs "$H/.npm/_cacache"; do
  if [ -e "$p" ]; then echo "LEFT  $p"; else echo "gone  $p"; fi
done
echo "== 进程 =="
pgrep -f 'dsh/lib/bin.js' >/dev/null 2>&1 && echo "web RUNNING" || echo "web stopped"
pgrep -f 'dsh-control.js' >/dev/null 2>&1 && echo "ctl RUNNING" || echo "ctl stopped"
echo "== 端口 =="
grep -qi ":$(printf '%04X' 63615) " /proc/net/tcp && echo "63615 listen" || echo "63615 free"
grep -qi ":$(printf '%04X' 63616) " /proc/net/tcp && echo "63616 listen" || echo "63616 free"
echo "== Termux 运行环境是否保留 =="
for b in node npm git rg; do
  [ -x "$T/bin/$b" ] && echo "keep  $b" || echo "MISSING $b"
done
echo "== 备份 =="
ls -l /data/local/tmp/dsh-backup/.dsh/.credentials.yaml 2>&1
