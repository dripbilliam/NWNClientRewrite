// Private DM trial only. The fixture's raw, zlib and Zstandard files are
// authored data. Neither a server address nor a resource path is configurable.
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { zstdDecompressSync } from 'node:zlib';
import { decodeNWSyncBlob } from '../../../electron/nwsync_content.mjs';
import { nwsyncFixture } from '../nwsync-fixture.mjs';

const recovery = process.env.NWNANALOG_TRANSFER_RECOVERY === '1';
const profile = process.cwd();
const profiles = fileURLToPath(new URL('../../../.cache/alloy-host/trial-profiles/', import.meta.url));
const cacheDirectory = path.join(profile, 'server-content');
const digest = bytes => createHash('sha1').update(bytes).digest('hex');
const dataPath = ({hash}) => '/data/sha1/' + hash.slice(0,2) + '/' + hash.slice(2,4) + '/' + hash;

async function verify(fixture) {
    const {hash, entries, requests} = fixture;
    const manifestRequests = requests.filter(r => r.url === '/manifests/' + hash);
    const dataRequests = requests.filter(r => r.url.startsWith('/data/'));
    const aborted = manifestRequests.filter(r => r.aborted && !r.complete && r.status === 200);
    const rejected = dataRequests.filter(r => r.complete && !r.aborted && r.status === 404);
    if (recovery) {
        // The first read must actually be interrupted by the client. The next
        // manifest survives the data error and remains cached through rejoin.
        if (requests.some(r => r.method !== 'GET') ||
            manifestRequests.length !== 2 || aborted.length !== 1 || aborted[0] !== manifestRequests[0] ||
            rejected.length !== 1 || rejected[0] !== dataRequests[0] ||
            !entries.some(entry => dataPath(entry) === rejected[0].url) ||
            requests.indexOf(manifestRequests[1]) >= requests.indexOf(rejected[0]))
            throw Error('Unexpected transfer recovery sequence');
    }
    const completed = recovery ? requests.filter(r => r !== aborted[0] && r !== rejected[0]) : requests;
    const manifests = completed.filter(r => r.url === '/manifests/' + hash).length;
    const objects = completed.filter(r => r.url.startsWith('/data/'));
    if (!manifests || objects.length !== entries.length ||
        completed.some(r => !r.complete || r.status !== 200 || r.aborted) ||
        digest(await fs.readFile(path.join(cacheDirectory, 'manifests', hash))) !== hash)
        throw Error('Incomplete private transfer');
    for (const entry of entries) {
        if (objects.filter(r => r.url === dataPath(entry)).length !== 1)
            throw Error('Missing or repeated data request');
        const encoded = await fs.readFile(path.join(cacheDirectory, 'objects', entry.hash));
        const bytes = await decodeNWSyncBlob(encoded, {
            decompressZstd: (data, size) => zstdDecompressSync(data, {maxOutputLength:size}),
            maxBytes: entry.size
        });
        if (bytes.length !== entry.size || digest(bytes) !== entry.hash)
            throw Error('Invalid cached trial data');
    }
    await fs.writeFile(path.join(profile, 'transfer-proof.json'), JSON.stringify({
        hash, manifests, downloads:objects.length, cached:entries.length, repeated:0,
        ...(recovery ? {abortedManifests:aborted.length, rejectedData:rejected.length} : {})
    }) + '\n', {flag:'wx'});
}

async function run() {
    if (process.env.NWNANALOG_TRANSFER_TRIAL !== '1' ||
        !/^alloy-join-functional-gui39notice-dm-[a-z0-9]{1,24}$/.test(path.basename(profile)) ||
        path.relative(profiles, path.dirname(profile)) !== '' || path.relative(profile, await fs.realpath(profile)) !== '')
        throw Error('Unexpected private profile');
    await fs.mkdir(cacheDirectory);
    const fixture = await nwsyncFixture({manifestDelay:400,recovery});
    try {
        const {hash, entries} = fixture;
        if (hash !== 'f0d2810094a755f78d8032139b82c0c63eb71890' || entries.length !== 13 ||
            !/^http:\/\/127\.0\.0\.1:[0-9]+\/$/.test(fixture.url))
            throw Error('Unexpected trial data');
        fixture.setDelay(450);
        const url = fixture.url;
        await fs.writeFile(path.join(profile, 'transfer.json'),
            JSON.stringify({url, hash, cacheDirectory, entries:entries.length}) + '\n', {flag:'wx'});
        process.stdout.write('ready\n');
        // A closed launcher pipe is also a stop request on exceptional exit.
        let command = '';
        for await (const chunk of process.stdin) command += chunk.toString('ascii');
        if (command.trim() === 'verify') await verify(fixture);
    } finally {
        await fixture.close();
        await fs.unlink(fixture.descriptorPath);
        await fs.rmdir(fixture.directory);
    }
}

run().catch(() => process.exit(1));
