#!/system/bin/sh
T=/data/data/com.termux/files/usr
H=/data/data/com.termux/files/home
B=/data/local/tmp/dsh-backup
echo "== current =="
ls -la "$H/.dsh" 2>&1
if [ -f "$B/.dsh/.credentials.yaml" ]; then
  cp -a "$B/.dsh/.credentials.yaml" "$H/.dsh/.credentials.yaml"
  chown 0:0 "$H/.dsh/.credentials.yaml"
  chmod 600 "$H/.dsh/.credentials.yaml"
  echo "RESTORED credentials ($(wc -c < "$H/.dsh/.credentials.yaml") bytes)"
else
  echo "NO BACKUP"
fi
if [ -f "$B/.dsh/.anonymous-user-id" ]; then
  cp -a "$B/.dsh/.anonymous-user-id" "$H/.dsh/.anonymous-user-id"
  chown 0:0 "$H/.dsh/.anonymous-user-id"
  echo "RESTORED anonymous-id"
fi
