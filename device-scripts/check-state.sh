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

echo "===== 进程 ====="
ps -A -o PID,USER,ARGS 2>/dev/null | grep -E 'dsh|bin\.js' | grep -v grep | head -5

echo
echo "===== DSH_HOME 内容 ====="
find "$DSH_HOME" -maxdepth 2 -type f 2>/dev/null | head -20

echo
echo "===== 配置文件里的 key ====="
for f in "$DSH_HOME/config.json" "$DSH_HOME/settings.json" "$DSH_HOME/auth.json"; do
  [ -f "$f" ] && { echo "-- $f --"; head -c 600 "$f"; echo; }
done

echo
echo "===== bash 是否可用（dsh 工具链前提）====="
ls -l "$T/bin/bash" 2>&1
"$T/bin/bash" -c 'echo bash-ok; id -u' 2>&1

echo
echo "===== bwrap / landlock 探测（sandbox 依赖）====="
command -v bwrap 2>&1 || echo "bwrap: 无"
ls /dev/bwrap 2>&1 | head -1

echo
echo "===== done ====="
