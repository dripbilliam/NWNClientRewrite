import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import test from 'node:test';
import {zstdDecompressSync} from 'node:zlib';
import {nwsyncFixture} from '../../godot-client/tools/nwsync-fixture.mjs';
import {NWSyncContent} from '../../electron/nwsync_content.mjs';
import {NativeManifestStores} from '../../electron/nwsync_native_store.mjs';
import {parseNWSyncManifest} from '../../src/nwsync_manifest.js';
import {DatabaseSync} from 'node:sqlite';

async function trial(t) {
    const fixture = await nwsyncFixture();
    fixture.setDelay(0);
    const stores = new NativeManifestStores(fixture.directory);
    t.after(async () => {
        await fixture.close();
        await stores.close();
        const owned = await fs.realpath(fixture.directory);
        assert.equal(path.dirname(owned), await fs.realpath(os.tmpdir()));
        assert.match(path.basename(owned), /^nwn-godot-nwsync-[A-Za-z0-9]{6}$/);
        await fs.rm(owned, {recursive: true});
    });
    return {...fixture, stores, icon: fixture.entries.find(row => row.name === 'gd_sync_icon')};
}

function readRecord(directory, hash) {
    const db = new DatabaseSync(path.join(directory, 'nwsyncdata_0.sqlite3'), {readOnly: true});
    try {
        const row = db.prepare('SELECT data FROM resrefs WHERE sha1=?').get(hash);
        return Buffer.from(row.data);
    } finally { db.close(); }
}

test('private cache reentry preserves the NSYC frame and retires both stores on client exit', async t => {
    const {stores, icon, cacheDirectory, hash, url, entries, requests} = await trial(t);
    const directories = [];
    for (const online of [true, false]) {
        const owner = new NWSyncContent({directory: cacheDirectory, nativeStores: stores});
        try {
            const view = await owner.findManifest(hash, online ? {advertisement: {url}} : undefined);
            directories.push(view.storeDirectory);
        } finally { owner.close(); }
    }
    assert.equal(requests.length, entries.length + 1);
    assert.notEqual(directories[0], directories[1]);
    const encoded = await fs.readFile(path.join(cacheDirectory, 'objects', icon.hash));
    for (const dir of directories) assert.deepEqual(readRecord(dir, icon.hash), encoded);
    await stores.close();
    for (const dir of directories) await assert.rejects(fs.stat(dir), {code:'ENOENT'});
});

test('complete installed catalogs stay read only and a missing icon admits exactly its download', async t => {
    const {stores, icon, directory, cacheDirectory, hash, url, entries, requests} = await trial(t);
    const manifest = parseNWSyncManifest(await (await fetch(url + 'manifests/' + hash)).arrayBuffer());
    const installed = new Set(entries.map(row => row.hash));
    const reader = {
        manifest: async () => manifest,
        inventory: async () => installed,
        blob: async key => { assert.equal(key, icon.hash); return null; },
        decompress: bytes => zstdDecompressSync(bytes),
        close() {}
    };
    for (const complete of [true, false]) {
        if (!complete) installed.delete(icon.hash);
        const owner = new NWSyncContent({
            nativeDirectory: directory, directory: cacheDirectory, nativeStores: stores, readerFactory: () => reader
        });
        try {
            const {storeDirectory} = await owner.findManifest(hash, {advertisement: {url}});
            if (complete) assert.equal(storeDirectory, undefined);
            else assert.deepEqual(readRecord(storeDirectory, icon.hash),
                await fs.readFile(path.join(cacheDirectory, 'objects', icon.hash)));
            assert.equal(requests.length, complete ? 1 : 2);
        } finally { owner.close(); }
    }
});

test('failed transfer never publishes a private shard and client exit removes the partial store', async t => {
    const {stores, directory, cacheDirectory, hash, url, setFailure} = await trial(t);
    setFailure(true);
    const client = new NWSyncContent({directory: cacheDirectory, nativeStores: stores});
    try {
        await assert.rejects(client.findManifest(hash, {advertisement:{url}}), /NWSync repository returned HTTP/);
    } finally { client.close(); }
    await stores.close();
    assert.ok(!(await fs.readdir(directory)).some(name => name.startsWith('nwsync-')));
});
