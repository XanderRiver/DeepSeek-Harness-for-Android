// Migrate the Termux profile into the Ubuntu profile before DSH Web starts.
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { zstdCompressSync, zstdDecompressSync } = require('node:zlib');

const [source, target, workspace] = process.argv.slice(2);
const legacyHome = '/data/data/com.termux/files/home';
const logName = /^session(?:\.v([1-9][0-9]*))?\.jsonl(\.zstd)?$/u;
const storageFile = 'storages/workspace.json';

function entries(dir) {
    try {
        return fs.readdirSync(dir, { withFileTypes: true });
    } catch (error) {
        if (error.code === 'ENOENT') return [];
        throw error;
    }
}

// Write beside the final path so an interrupted copy cannot publish a partial file.
async function publish(file, write) {
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    const temporary = `${file}.migration-${randomUUID()}`;
    const fd = fs.openSync(temporary, 'wx', 0o600);
    try {
        try {
            await write(fd);
            fs.fsyncSync(fd);
        } finally {
            fs.closeSync(fd);
        }
        fs.renameSync(temporary, file);
    } finally {
        fs.rmSync(temporary, { force: true });
    }
}

function workspacePath(cwd) {
    if (cwd === undefined) return undefined;
    for (const alias of ['/workspace', `${legacyHome}/workspace`]) {
        if (cwd === alias || cwd.startsWith(`${alias}/`)) return workspace + cwd.slice(alias.length);
    }
    return cwd;
}

function encodeUnit(unit) {
    return `~${unit.charCodeAt(0).toString(16).toUpperCase().padStart(4, '0')}`;
}

// The session backend checks this directory name against the log header.
function bucket(cwd) {
    if (cwd === undefined) return '_no-cwd';
    const readable = cwd.replace(/[\\/:]+/g, '-').replace(/[^A-Za-z0-9._-]/g, encodeUnit);
    return `--${(readable.replace(/^-+/, '') || 'root').slice(0, 251)}--`;
}

function sessionDir(id) {
    if (id === '.' || id === '..') return id.replace(/\./g, encodeUnit);
    return id.replace(/[^A-Za-z0-9._-]/g, encodeUnit);
}

// DSH writes its header as a standalone Zstandard frame. Keep all later frames byte-for-byte.
function firstFrameEnd(data) {
    if (data.length < 5 || data.readUInt32LE(0) !== 0xfd2fb528) throw new Error('invalid Zstandard header frame');
    const descriptor = data[4];
    const singleSegment = (descriptor & 32) !== 0;
    const sizeFlag = descriptor >>> 6;
    const dictionaryFlag = descriptor & 3;
    let offset = 5 + (singleSegment ? 0 : 1) + (dictionaryFlag === 3 ? 4 : dictionaryFlag);
    offset += sizeFlag === 0 ? Number(singleSegment) : 1 << sizeFlag;
    while (offset + 3 <= data.length) {
        const header = data.readUIntLE(offset, 3);
        const type = (header >>> 1) & 3;
        if (type === 3) break;
        offset += 3 + (type === 1 ? 1 : header >>> 3);
        if (header & 1) {
            const end = offset + (descriptor & 4 ? 4 : 0);
            if (end <= data.length) return end;
            break;
        }
    }
    throw new Error('incomplete Zstandard header frame');
}

// Yield only newline-terminated records, as DSH does when recovering a torn tail.
async function* completeLines(file) {
    let tail = Buffer.alloc(0);
    for await (const chunk of fs.createReadStream(file)) {
        const data = tail.length ? Buffer.concat([tail, chunk]) : chunk;
        const end = data.lastIndexOf(10);
        if (end === -1) {
            tail = data;
            continue;
        }
        yield data.subarray(0, end + 1);
        tail = data.subarray(end + 1);
    }
}

async function readHeader(log) {
    let header;
    if (log.compressed) {
        const fd = fs.openSync(log.file, 'r');
        try {
            // Session headers contain identity metadata only, with no messages or attachments.
            const buffer = Buffer.alloc(64 * 1024);
            const head = buffer.subarray(0, fs.readSync(fd, buffer));
            log.headerEnd = firstFrameEnd(head);
            header = JSON.parse(zstdDecompressSync(head.subarray(0, log.headerEnd)).toString('utf8'));
        } finally {
            fs.closeSync(fd);
        }
    } else {
        for await (const data of completeLines(log.file)) {
            header = JSON.parse(data.subarray(0, data.indexOf(10)).toString('utf8'));
            break;
        }
    }
    if (header?.type !== 'session' || typeof header.id !== 'string' || !header.id ||
        (header.cwd !== undefined && (typeof header.cwd !== 'string' || !header.cwd))) {
        throw new Error('invalid session header');
    }
    return header;
}

async function sessions(root) {
    const result = [];
    for (const project of entries(root).filter(entry => entry.isDirectory())) {
        const projectDir = path.join(root, project.name);
        for (const session of entries(projectDir).filter(entry => entry.isDirectory())) {
            const directory = path.join(projectDir, session.name);
            for (const artifact of entries(directory)) {
                const match = artifact.name.match(logName);
                if (!match || !artifact.isFile()) continue;
                const log = { file: path.join(directory, artifact.name), compressed: Boolean(match[2]) };
                try {
                    log.header = await readHeader(log);
                } catch (error) {
                    throw new Error(`读取会话 ${artifact.name}（${session.name}）失败`, { cause: error });
                }
                log.cwd = workspacePath(log.header.cwd);
                log.relative = path.join(bucket(log.cwd), sessionDir(log.header.id), `session${match[1] ? `.v${match[1]}` : ''}.jsonl.zstd`);
                result.push(log);
            }
        }
    }
    return result;
}

async function writeSession(log, destination) {
    if (log.compressed && log.cwd === log.header.cwd) {
        await copyFile(log.file, destination);
        return;
    }
    await publish(destination, async fd => {
        const header = { ...log.header, cwd: log.cwd };
        fs.writeFileSync(fd, zstdCompressSync(`${JSON.stringify(header)}\n`));
        if (log.compressed) {
            for await (const chunk of fs.createReadStream(log.file, { start: log.headerEnd })) fs.writeFileSync(fd, chunk);
        } else {
            let first = true;
            for await (const data of completeLines(log.file)) {
                const events = first ? data.subarray(data.indexOf(10) + 1) : data;
                first = false;
                if (events.length) fs.writeFileSync(fd, zstdCompressSync(events));
            }
        }
    });
}

async function copyFile(from, to) {
    await publish(to, async fd => {
        for await (const chunk of fs.createReadStream(from)) fs.writeFileSync(fd, chunk);
    });
}

async function copyMissing(from, to) {
    const existing = fs.lstatSync(to, { throwIfNoEntry: false });
    if (existing && !existing.isDirectory()) return;
    const item = fs.lstatSync(from, { throwIfNoEntry: false });
    if (item?.isFile() && !existing) await copyFile(from, to);
    if (item?.isDirectory()) {
        for (const entry of entries(from)) await copyMissing(path.join(from, entry.name), path.join(to, entry.name));
    }
}

function loadWorkspace(root) {
    const file = path.join(root, storageFile);
    if (!fs.existsSync(file)) return undefined;
    const data = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (data.unit?.name !== 'workspace' || data.unit.version !== 2 ||
        !Array.isArray(data.global?.workspaceIds) || !data.tables?.workspaces) {
        throw new Error(`无法识别工作区注册表：${file}`);
    }
    return data;
}

function mergeWorkspaces(previous, saved, logs) {
    if (!previous && !saved && logs.length === 0) return undefined;
    const global = { ...saved?.global, initialized: true, workspaceIds: [], archivedSessionIds: [], pinnedSessionIds: [] };
    const workspaces = Object.create(null);
    const byPath = new Map();
    const owners = new Set();
    const flags = ['archivedSessionIds', 'pinnedSessionIds'];
    for (const registry of [saved, previous]) {
        if (!registry) continue;
        const idMap = new Map();
        const existingOwners = new Set(owners);
        for (const key of flags) {
            for (const id of registry.global[key] ?? []) {
                if (!existingOwners.has(id) && !global[key].includes(id)) global[key].push(id);
            }
        }
        for (const id of registry.global.workspaceIds) {
            const record = registry.tables.workspaces[id];
            if (!record || typeof record.path !== 'string' || !Array.isArray(record.sessionIds)) {
                throw new Error(`工作区注册表缺少有效记录：${id}`);
            }
            const cwd = workspacePath(record.path);
            let destination = byPath.get(cwd);
            if (!destination) {
                destination = Object.hasOwn(workspaces, id) ? randomUUID() : id;
                byPath.set(cwd, destination);
                global.workspaceIds.push(destination);
                workspaces[destination] = { ...record, path: cwd, sessionIds: [] };
            }
            idMap.set(id, destination);
            for (const session of record.sessionIds) {
                if (owners.has(session)) continue;
                owners.add(session);
                workspaces[destination].sessionIds.push(session);
            }
        }
        global.defaultWorkspaceId ??= idMap.get(registry.global.defaultWorkspaceId) ?? registry.global.defaultWorkspaceId;
    }
    for (const { header, cwd } of logs) {
        if (!cwd || owners.has(header.id)) continue;
        let id = byPath.get(cwd);
        if (!id) {
            if (!fs.statSync(cwd, { throwIfNoEntry: false })?.isDirectory()) continue;
            id = randomUUID();
            byPath.set(cwd, id);
            global.workspaceIds.push(id);
            const now = new Date().toISOString();
            workspaces[id] = { path: cwd, title: path.basename(cwd) || cwd, sessionIds: [], createdAt: now, updatedAt: now };
        }
        owners.add(header.id);
        workspaces[id].sessionIds.push(header.id);
    }
    global.pinnedSessionIds = global.pinnedSessionIds.filter(id => !global.archivedSessionIds.includes(id));
    return { unit: { name: 'workspace', version: 2 }, global, tables: { workspaces } };
}

async function migrate() {
    const sessionsDir = path.join(target, 'sessions');
    const existing = await sessions(sessionsDir);
    const legacy = source ? await sessions(path.join(source, 'sessions')) : [];
    const currentRegistry = loadWorkspace(target);
    const legacyRegistry = source ? loadWorkspace(source) : undefined;
    const chosen = new Map();
    const currentProjects = new Map(existing.map(log => [log.header.id, path.dirname(log.relative)]));
    for (const log of existing) {
        // A canonical file already written by DSH wins over a stale copy.
        if (!chosen.has(log.relative) || log.file === path.join(sessionsDir, log.relative)) chosen.set(log.relative, log);
    }
    for (const log of legacy) {
        const project = currentProjects.get(log.header.id);
        if (project !== undefined && project !== path.dirname(log.relative)) continue;
        // Fill missing generations, including after an interrupted earlier import.
        if (!chosen.has(log.relative)) chosen.set(log.relative, log);
    }
    const projects = new Map();
    for (const [relative, log] of chosen) {
        const project = path.dirname(relative);
        if (projects.has(log.header.id) && projects.get(log.header.id) !== project) {
            throw new Error(`会话 ${log.header.id} 在多个工作区中存在，无法安全合并`);
        }
        projects.set(log.header.id, project);
    }
    const merged = mergeWorkspaces(legacyRegistry, currentRegistry, [...chosen.values()]);
    if (source) {
        for (const name of ['.credentials.yaml', '.anonymous-user-id', 'settings.yaml', 'attachments']) {
            await copyMissing(path.join(source, name), path.join(target, name));
        }
        for (const entry of entries(path.join(source, 'storages'))) {
            if (['workspace.json', 'workspace', 'session_projcache', 'session_projcache.json'].includes(entry.name)) continue;
            await copyMissing(path.join(source, 'storages', entry.name), path.join(target, 'storages', entry.name));
        }
    }
    for (const [relative, log] of chosen) {
        const destination = path.join(sessionsDir, relative);
        if (destination !== log.file) await writeSession(log, destination);
    }
    if (merged) await publish(path.join(target, storageFile), fd => fs.writeFileSync(fd, `${JSON.stringify(merged, null, 2)}\n`));
    const obsolete = existing.filter(log => log.file !== path.join(sessionsDir, log.relative));
    if (obsolete.length) {
        // Retain files from earlier broken 2.0 imports outside the session discovery tree.
        const backup = path.join(target, 'termux-migration-backup');
        for (const log of obsolete) {
            const file = path.join(backup, path.relative(sessionsDir, log.file));
            fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
            fs.renameSync(log.file, fs.existsSync(file) ? `${file}.${randomUUID()}` : file);
        }
    }
    await publish(path.join(target, 'migrated-termux-v2'), fd => fs.writeFileSync(fd, 'complete\n'));
    console.log(`Termux 迁移完成，共核对 ${projects.size} 个会话、${merged?.global.workspaceIds.length ?? 0} 个工作区`);
}

migrate().catch(error => {
    console.error(`${error.message}${error.cause?.code ? ` (${error.cause.code})` : ''}`);
    process.exitCode = 1;
});
