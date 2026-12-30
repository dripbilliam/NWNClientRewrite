import fs from 'node:fs/promises';
import path from 'node:path';
import {promisify} from 'node:util';
import {zstdCompress} from 'node:zlib';

const compress = promisify(zstdCompress);
// Native file requests from TexRegistry, ShaderResource and ModelFeed. Publish
// every supplied format. Selection, alias resolution and demand stay with CX
// and the existing catalog. Non-file game data keeps its original provider.
const fileTypes = new Set([3, 6, 2002, 2016, 2022, 2033, 2052, 2053, 2069]);

// The repository may use plain or deflated transfers. At the network storage
// boundary write native NSYC v3 Zstandard records. Preserve a verified NSYC
// Zstandard record byte for byte, including its original frame.
async function record({encoded, bytes}) {
    if (encoded.length >= 24 && encoded.toString('ascii', 0, 4) === 'NSYC' &&
        encoded.readUInt32LE(8) === 2) return encoded;
    const header = Buffer.alloc(24);
    header.write('NSYC');
    header.writeUInt32LE(3, 4);
    header.writeUInt32LE(2, 8);
    header.writeUInt32LE(bytes.length, 12);
    header.writeUInt32LE(1, 16);
    return Buffer.concat([header, await compress(bytes)]);
}

// The launcher owns these immutable, per-manifest stores until the client
// process exits. CX workers can retain read handles across a module edge.
export class NativeManifestStores {
    #pending = new Set();
    #owned = new Set();
    #closed = false;
    constructor(root) {
        if (!path.isAbsolute(root)) throw Error('Missing session directory');
        this.root = root;
    }
    async publish(hash, entries, installed, receive, check) {
        if (this.#closed) throw Error('NWSync session retired');
        const rows = entries.filter(entry => fileTypes.has(entry.type));
        if (!rows.length || (installed && rows.every(row => installed.has(row.hash)))) {
            await receive(null);
            return '';
        }
        const work = this.#write(hash, rows, receive, () => {
            if (this.#closed) throw Error('NWSync session retired');
            check();
        });
        this.#pending.add(work);
        try { return await work; }
        finally { this.#pending.delete(work); }
    }
    async #write(hash, rows, receive, check) {
        const {DatabaseSync} = await import('node:sqlite');
        check();
        const directory = await fs.mkdtemp(path.join(this.root, 'nwsync-'));
        this.#owned.add(directory);
        const db = new DatabaseSync(path.join(directory, 'nwsyncmeta.sqlite3'));
        try {
            db.prepare('ATTACH DATABASE ? AS shard').run(path.join(directory, 'nwsyncdata_0.sqlite3'));
            db.exec(`BEGIN;
                CREATE TABLE shards(id INTEGER PRIMARY KEY);
                INSERT INTO shards(id) VALUES(1);
                CREATE TABLE manifest_resrefs(manifest_sha1 TEXT, resref_sha1 TEXT,
                    resref TEXT, restype INTEGER, PRIMARY KEY(manifest_sha1,resref,restype));
                CREATE TABLE shard.resrefs(sha1 TEXT PRIMARY KEY, data BLOB, size INTEGER);`);
            const link = db.prepare('INSERT INTO manifest_resrefs VALUES(?,?,?,?)');
            const store = db.prepare('INSERT INTO shard.resrefs VALUES(?,?,?)');
            const required = new Set(rows.map(row => row.hash));
            // Receive runs the ordinary bounded download and validation queue.
            // A single blob may supply several names or types in this manifest.
            await receive({
                needs: key => required.has(key),
                async write(key, source) {
                    const bytes = await record(source);
                    check();
                    store.run(key, bytes, source.bytes.length);
                    required.delete(key);
                }
            });
            check();
            if (required.size) throw Error('Incomplete native NWSync store');
            for (const entry of rows) link.run(hash, entry.hash, entry.name, entry.type);
            db.exec('COMMIT');
            return directory;
        } finally {
            db.close();
        }
    }
    async close() {
        this.#closed = true;
        await Promise.allSettled([...this.#pending]);
        for (const dir of this.#owned) {
            for (const file of ['nwsyncmeta.sqlite3', 'nwsyncdata_0.sqlite3']) {
                await fs.unlink(path.join(dir, file)).catch(e => { if (e.code !== 'ENOENT') throw e; });
            }
            await fs.rmdir(dir);
            this.#owned.delete(dir);
        }
    }
}
