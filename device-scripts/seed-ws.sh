#!/system/bin/sh
T=/data/data/com.termux/files/usr
H=/data/data/com.termux/files/home
WS=/data/dsh-workspace
WJ="$H/.dsh/storages/workspace.json"
mkdir -p "$H/.dsh/storages"
"$T/bin/node" -e '
const fs = require("fs"), crypto = require("crypto");
const f = process.argv[1], p = process.argv[2];
let j = { unit: { name: "workspace", version: 2 },
          global: { initialized: true, workspaceIds: [], archivedSessionIds: [], pinnedSessionIds: [] },
          tables: { workspaces: {} } };
try { j = JSON.parse(fs.readFileSync(f, "utf8")); } catch (e) {}
j.global = j.global || {};
j.global.workspaceIds = j.global.workspaceIds || [];
j.tables = j.tables || {};
j.tables.workspaces = j.tables.workspaces || {};
const hit = Object.values(j.tables.workspaces).some(function (w) { return w && w.path === p; });
if (hit) {
  console.log("EXISTS");
} else {
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  const parts = p.split("/").filter(Boolean);
  j.tables.workspaces[id] = { path: p, title: parts[parts.length - 1] || p,
                              sessionIds: [], createdAt: now, updatedAt: now };
  j.global.workspaceIds.push(id);
  fs.writeFileSync(f, JSON.stringify(j, null, 2));
  console.log("SEEDED " + id);
}
' "$WJ" "$WS" </dev/null
chown 10406:10406 "$WJ" 2>/dev/null
chmod 600 "$WJ" 2>/dev/null
echo "--- result ---"
cat "$WJ"
