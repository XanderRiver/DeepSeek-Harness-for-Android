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

D=$T/lib/node_modules/@deepseek-ai/dsh/node_modules

echo "===== 重写 bin/dsh 包装（加 --expose-internals）====="
rm -f "$T/bin/dsh"
cat > "$T/bin/dsh" <<'WRAP'
#!/system/bin/sh
T=/data/data/com.termux/files/usr
export PREFIX=$T
export PATH=$T/bin:/system/bin
export LD_LIBRARY_PATH=$T/lib
[ -n "$TMPDIR" ] || export TMPDIR=$T/tmp
exec "$T/bin/node" --expose-internals "$T/lib/node_modules/@deepseek-ai/dsh/lib/bin.js" "$@"
WRAP
chmod 755 "$T/bin/dsh"
chown 10406:10406 "$T/bin/dsh" 2>/dev/null
cat "$T/bin/dsh"

echo
echo "===== 测 addon ====="
"$T/bin/node" --expose-internals -e '
const a = require(process.argv[1]);
console.log("info:", JSON.stringify(a.getBindingInfo()));
const m = a.requireBuiltin("internal/modules/esm/loader");
console.log("esm loader:", typeof m.getOrInitializeCascadedLoader);
const e = m.getOrInitializeCascadedLoader();
console.log("cascaded resolveSync:", typeof e.resolveSync, "modern:", "getOrCreateModuleJob" in e);
const c = a.requireBuiltin("internal/modules/cjs/loader");
console.log("cjs Module._resolveFilename:", typeof c.Module._resolveFilename);
const h = a.requireBuiltin("internal/modules/helpers");
console.log("getCjsConditions:", typeof h.getCjsConditions);
const u = a.requireBuiltin("internal/modules/esm/utils");
console.log("getDefaultConditions:", typeof u.getDefaultConditions);
const r = a.requireBuiltin("internal/modules/esm/resolve");
console.log("defaultResolve:", typeof r.defaultResolve);
' "$D/node-addon-require-builtin" 2>&1

echo
echo "===== dsh --version 通过包装 ====="
"$T/bin/dsh" --version 2>&1 | head -3

echo
echo "===== done ====="
