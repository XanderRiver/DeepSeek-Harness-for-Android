#!/system/bin/sh
# DSH Android 卸载器 —— 由安装器 APK 以 root 身份执行
# 只清理 DSH 自己安装的东西；Termux 运行环境（node/npm/git 等 dpkg 包）保留。

T=/data/data/com.termux/files/usr
TU=/data/data/com.termux/files
export HOME=$TU/home
export PREFIX=$T

step() { echo "STEP: $*"; }
ok()   { echo "OK: $*"; }
warn() { echo "WARN: $*"; }
fail() { echo "FAIL: $*"; }

step "检查运行环境"
[ "$(id -u)" = "0" ] || { fail "必须以 root 运行"; exit 1; }
[ -d "$T" ] || warn "未发现 Termux 目录，仍继续清理残留"

step "停止进程"
pkill -f 'dsh/lib/bin.js' 2>/dev/null
pkill -f 'dsh-control.js' 2>/dev/null
pkill -f 'start-control.sh' 2>/dev/null
i=0
while [ $i -lt 10 ]; do
  pgrep -f 'dsh/lib/bin.js' >/dev/null 2>&1 || break
  sleep 1
  i=$((i + 1))
done
ok "进程已停止"

step "移除开机自启"
rm -f /data/adb/service.d/50-dsh.sh /data/adb/service.d/99-dsh-web.sh
ok "自启已移除"

step "移除 DSH 包"
rm -rf "$T/lib/node_modules/@deepseek-ai"
rm -rf "$T/lib/node_modules/.bin/dsh" "$T/lib/node_modules/.bin/dsh-start" \
       "$T/lib/node_modules/.bin/dsh-stop" "$T/lib/node_modules/.bin/dsh-status"
ok "npm 包已删除"

step "移除命令"
rm -f "$T/bin/dsh" "$T/bin/dsh-start" "$T/bin/dsh-stop" "$T/bin/dsh-status"
ok "命令已删除（xdg-open 属于 termux-tools，保留不动）"

step "移除配置与数据"
rm -rf "$HOME/.dsh" "$HOME/.dsh-run"
ok "配置、凭据、会话已删除"

step "移除工作区"
if [ -d /data/dsh-workspace ]; then
  n=$(ls -A /data/dsh-workspace 2>/dev/null | wc -l)
  rm -rf /data/dsh-workspace
  ok "工作区已删除（原有 $n 项）"
else
  ok "工作区不存在"
fi
rm -f "$HOME/workspace"

step "移除设备脚本"
rm -f /data/local/tmp/dsh-control.js /data/local/tmp/dsh-web-boot.sh \
      /data/local/tmp/dsh-web-stop.sh /data/local/tmp/start-control.sh
rm -rf /data/local/tmp/debs /data/local/tmp/Packages.new
ok "脚本与缓存已删除"

step "清理 npm 缓存中 DSH 相关条目"
if [ -d "$HOME/.npm/_cacache" ]; then
  before=$(du -sk "$HOME/.npm" 2>/dev/null | awk '{print $1}')
  rm -rf "$HOME/.npm/_cacache"
  ok "npm 缓存已清理（释放约 ${before:-0} KB）"
else
  ok "无 npm 缓存"
fi

step "校验清理结果"
left=""
[ -e "$T/lib/node_modules/@deepseek-ai/dsh" ] && left="$left 包"
[ -e "$T/bin/dsh" ] && left="$left dsh命令"
[ -e "$HOME/.dsh" ] && left="$left 配置"
[ -e /data/dsh-workspace ] && left="$left 工作区"
[ -e /data/adb/service.d/50-dsh.sh ] && left="$left 自启"
pgrep -f 'dsh/lib/bin.js' >/dev/null 2>&1 && left="$left 进程"

if [ -n "$left" ]; then
  fail "仍有残留:$left"
  exit 2
fi

ok "Termux 运行环境（node/npm/git 等）已保留，重装时可直接复用"
echo "DONE"
