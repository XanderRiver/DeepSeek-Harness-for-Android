#!/system/bin/sh
# 卸载前备份：凭据、profile patch、工作区登记
H=/data/data/com.termux/files/home
B=/data/local/tmp/dsh-backup
rm -rf "$B"
mkdir -p "$B"
cp -a "$H/.dsh" "$B/.dsh" 2>/dev/null
echo "== backed up =="
ls -la "$B/.dsh" 2>&1
echo "== credentials =="
ls -l "$B/.dsh/.credentials.yaml" 2>&1
echo "== xdg-open before =="
ls -l /data/data/com.termux/files/usr/bin/xdg-open 2>&1
