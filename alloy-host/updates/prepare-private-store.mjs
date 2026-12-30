// Pass a new directory in the isolated build. The GPU session needs these
// stores to remain available after the loopback servers have exited.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {nwsyncFixture} from '../../godot-client/tools/nwsync-fixture.mjs';
import {installedNetworkResources} from '../../electron/installed_network_resources.mjs';
import {NativeManifestStores} from '../../electron/nwsync_native_store.mjs';

const root = path.resolve(process.argv[2]);
await fs.mkdir(root);
process.env.TEMP = process.env.TMP = root;
const stores = new NativeManifestStores(root);
const visits = [];
for (const label of ['A', 'B']) {
    const fixture = await nwsyncFixture({label});
    const {cacheDirectory, hash, url, entries} = fixture;
    const resources = installedNetworkResources({
        install: root, cacheDirectory, reuseInstalledNWSync: false,
        contentOptions: {nativeStores: stores}
    });
    try {
        fixture.setDelay(0);
        const {storeDirectory} = await resources.findManifest(hash, {advertisement: {url}});
        assert.ok(storeDirectory);
        assert.equal(fixture.requests.length, entries.length + 1);
        const icon = entries.find(entry => entry.name === 'gd_sync_icon');
        const original = await fs.readFile(path.join(cacheDirectory, 'objects', icon.hash));
        const db = new DatabaseSync(path.join(storeDirectory, 'nwsyncdata_0.sqlite3'), {readOnly: true});
        try {
            assert.deepEqual(Buffer.from(db.prepare('SELECT data FROM resrefs WHERE sha1=?').get(icon.hash).data), original);
        } finally { db.close(); }
        visits.push({cacheDirectory, hash, helper: '', nativeDirectory: '', storeDirectory});
    } finally {
        resources.close();
        await fixture.close();
    }
}
await fs.writeFile(path.join(root, 'visits.json'), JSON.stringify({visits}), {flag: 'wx'});
