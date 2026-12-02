#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T
export HOME=/data/data/com.termux/files/home
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
export TMPDIR=$T/tmp
export npm_config_cache=$HOME/.npm
export npm_config_registry=https://registry.npmjs.org/
export PYTHON=$T/bin/python3
export npm_config_fund=false
export npm_config_audit=false

echo "===== dsh 是否落地 ====="
ls -l "$T/bin/dsh" 2>&1
ls -ld "$T/lib/node_modules/@deepseek-ai/dsh" 2>&1
"$T/bin/node" "$T/lib/node_modules/@deepseek-ai/dsh/lib/bin.js" --version 2>&1 | head -5

echo
echo "===== 原生模块现状 ====="
for m in node-pty koffi; do
  d=$T/lib/node_modules/@deepseek-ai/dsh/node_modules/$m
  [ -d "$d" ] || d=$T/lib/node_modules/$m
  echo "-- $m: $([ -d "$d" ] && echo "$d" || echo 未找到)"
done
find "$T/lib/node_modules/@deepseek-ai" -maxdepth 3 -name '*.node' 2>/dev/null | head -20

echo
echo "===== 允许 install scripts 重跑 ====="
cd "$HOME" || exit 1
"$T/bin/node" "$T/lib/node_modules/npm/bin/npm-cli.js" install -g \
  --allow-scripts=@deepseek-ai/dsh-subprocess-local,koffi,node-pty,protobufjs \
  @deepseek-ai/dsh@0.2.2-rc.5 2>&1 | tail -40

echo
echo "===== chown ====="
chown -R 10406:10406 "$T/lib/node_modules" "$T/bin" 2>/dev/null

echo
echo "===== 验证 dsh ====="
"$T/bin/dsh" --version 2>&1 | head -5
echo "===== done ====="
