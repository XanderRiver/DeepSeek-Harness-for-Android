#!/system/bin/sh
H=/data/data/com.termux/files/home
echo "== .dsh tree =="
ls -la "$H/.dsh" 2>&1
echo "== storages =="
ls -la "$H/.dsh/storages" 2>&1
echo "== workspace.json =="
cat "$H/.dsh/storages/workspace.json" 2>&1
echo
echo "== workspace dir =="
ls -ld /data/dsh-workspace 2>&1
ls /data/dsh-workspace 2>&1 | head -20
