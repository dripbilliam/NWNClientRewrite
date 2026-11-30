import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {NWSyncContent} from '../electron/nwsync_content.mjs';
import {parseNWSyncManifest} from '../src/nwsync_manifest.js';

const sha1 = value => createHash('sha1').update(value).digest('hex');

function resource(name, text) {
 const data = Buffer.from(text);
 const blob = Buffer.alloc(16 + data.length);
 blob.write('NSYC');
 blob.writeUInt32LE(3, 4);
 blob.writeUInt32LE(data.length, 12);
 data.copy(blob, 16);
 return {name, hash:sha1(data), length:data.length, blob};
}

function manifest(resources) {
 const bytes = Buffer.alloc(16 + resources.length * 42);
 bytes.write('NSYM');
 bytes.writeUInt32LE(3, 4);
 bytes.writeUInt32LE(resources.length, 8);
 for (const [index, entry] of resources.entries()) {
  const offset = 16 + index * 42;
  bytes.write(entry.hash, offset, 20, 'hex');
  bytes.writeUInt32LE(entry.length, offset + 20);
  bytes.write(entry.name, offset + 24, 16, 'ascii');
  bytes.writeUInt16LE(2017, offset + 40);
 }
 return {hash:sha1(bytes), bytes};
}

async function temporary(t) {
 const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'nwn-storage-fixture-'));
 t.after(() => fs.rm(directory, {recursive:true, force:true}));
 return directory;
}

test('private NWSync storage metadata preserves Never until play and after reconnect', async t => {
 const directory = await temporary(t);
 const entry = resource('cell', 'fixture');
 const catalog = manifest([entry]);
 const resolved = [{kind:'nwsync', name:catalog.hash}];
 const owner = new NWSyncContent({directory, fetch:async url => new Response(url.pathname.includes('/manifests/') ? catalog.bytes : entry.blob)});
 await owner.findManifest(catalog.hash, {advertisement:{url:'https://fixture.invalid/content'}});
 await owner.recordStorage(resolved, 'Fixture Module', false);
 const record = path.join(directory, 'storage', catalog.hash + '.json');
 const read = async () => JSON.parse(await fs.readFile(record));
 assert.deepEqual(await read(), {version:1, name:'Fixture Module', origin:'fixture.invalid/content', played:0});
 const confirmed = owner.recordStorage(resolved, '', true);
 owner.close();
 await confirmed;
 const played = await read();
 assert.ok(played.played >= Math.floor(Date.now() / 1000) - 10);
 const offline = new NWSyncContent({directory, fetch() { throw Error('Offline'); }});
 try {
  await offline.findManifest(catalog.hash);
  await offline.recordStorage(resolved, '', false);
  assert.deepEqual(await read(), played);
  await offline.recordStorage([{kind:'nwsync', name:'a'.repeat(40)}], 'Absent Manifest', true);
  assert.deepEqual(await fs.readdir(path.dirname(record)), [path.basename(record)]);
 } finally { offline.close(); }
});

test('an installed cache manifest gets replacement play metadata without changing its storage', async t => {
 const directory = await temporary(t);
 const entry = resource('native_cell', 'fixture');
 const catalog = manifest([entry]);
 const installed = path.join(directory,'installed');
 const cache = path.join(directory,'cache');
 await fs.mkdir(installed);
 const content = new NWSyncContent({directory:cache,nativeDirectory:installed,readerFactory:() => ({
  manifest:async () => parseNWSyncManifest(catalog.bytes),
  inventory:async () => new Set([entry.hash]),
  close() {},
 })});
 t.after(() => content.close());
 const resolved = [{kind:'nwsync',name:catalog.hash}];
 await content.findManifest(catalog.hash);
 await content.recordStorage(resolved, 'Installed Module', false);
 await assert.rejects(fs.readdir(path.join(cache,'storage')), {code:'ENOENT'});
 await content.recordStorage(resolved, 'Installed Module', true);
 const record = JSON.parse(await fs.readFile(path.join(cache,'storage',catalog.hash+'.json')));
 assert.ok(record.played > 0);
 assert.deepEqual(await fs.readdir(installed), []);
});

test('a content session waits for a live cache writer and holds its marker until close', async t => {
 const directory = await temporary(t);
 const leaseDirectory = path.join(directory,'storage-leases');
 const writer = path.join(leaseDirectory,`write-${process.pid}-${'a'.repeat(32)}`);
 await fs.mkdir(writer,{recursive:true});
 const entry = resource('leased_cell','fixture');
 const catalog = manifest([entry]);
 let fetched = 0;
 const owner = new NWSyncContent({directory,fetch:async url => {
  fetched++;
  return new Response(url.pathname.includes('/manifests/') ? catalog.bytes : entry.blob);
 }});
 t.after(() => owner.close());
 const loaded = owner.findManifest(catalog.hash,{advertisement:{url:'https://fixture.invalid/content'}});
 try {
  for(let attempt=0;attempt<20&&(await fs.readdir(leaseDirectory)).length<2;attempt++)await delay(10);
  assert.equal((await fs.readdir(leaseDirectory)).length,2);
  assert.equal(fetched,0);
 } finally { await fs.rmdir(writer); }
 await loaded;
 assert.equal(fetched,2);
 assert.match((await fs.readdir(leaseDirectory)).join(''),new RegExp(`^read-${process.pid}-[0-9a-f]{32}$`));
 owner.close();
 for(let attempt=0;attempt<20&&(await fs.readdir(leaseDirectory)).length;attempt++)await delay(10);
 assert.deepEqual(await fs.readdir(leaseDirectory),[]);
});

async function installedFixture(directory, protectedHash) {
 const {DatabaseSync} = await import('node:sqlite');
 await fs.mkdir(directory);
 const metadata = new DatabaseSync(path.join(directory, 'nwsyncmeta.sqlite3'));
 const shard = new DatabaseSync(path.join(directory, 'nwsyncdata_0.sqlite3'));
 try {
  metadata.exec(`
   create table shards (id integer primary key, serial integer);
   insert into shards values (1, 0);
   create table manifests (sha1 text primary key, origin_url text, created_at integer, last_used_at integer, pinned integer);
   create table manifest_metadata (manifest_sha1 text primary key, module_name text, description text, includes_module_contents integer);
   create table manifest_resrefs (manifest_sha1 text, resref_sha1 text, resref text, restype integer, created_at integer);
  `);
  shard.exec('create table resrefs (sha1 text primary key, data blob, size integer, created_at integer)');
  const m = metadata.prepare('insert into manifests values (?, ?, ?, ?, 0)');
  const d = metadata.prepare('insert into manifest_metadata values (?, ?, ?, ?)');
  const r = metadata.prepare('insert into manifest_resrefs values (?, ?, ?, 2017, 0)');
  const s = shard.prepare('insert into resrefs values (?, ?, ?, 0)');
  const hashes = ['a','b','c','d'].map(character => character.repeat(40));
  const blobs = ['1','2','3'].map(character => character.repeat(40));
  for (const [index, size] of [10,14,21].entries()) s.run(blobs[index], Buffer.alloc(size), size);
  m.run(hashes[0], 'https://user:fixture@fixture.invalid/modules?secret=absent#unused', 600, 200);
  m.run(hashes[1], 'https://fixture.invalid/servers', 700, 100);
  m.run(hashes[2], 'https://fixture.invalid/unplayed', 500, 0);
  m.run(hashes[3], 'https://fixture.invalid/unclassified', 700, 0);
  d.run(hashes[0], 'Alpha', '', 1);
  d.run(hashes[1], '', 'beta', 0);
  d.run(hashes[2], 'Gamma', '', 0);
  d.run(hashes[3], 'Unclassified', '', null);
  r.run(hashes[0], blobs[0], 'unique');
  r.run(hashes[0], blobs[0], 'alias');
  r.run(hashes[0], blobs[1], 'shared');
  r.run(hashes[1], blobs[1], 'shared');
  r.run(hashes[2], blobs[2], 'unique');
  if (protectedHash) r.run(hashes[3], protectedHash, 'cross_cache');
 } finally {
  shard.close();
  metadata.close();
 }
}

async function privateFixture(directory) {
 for (const name of ['manifests','objects','storage']) await fs.mkdir(path.join(directory,name), {recursive:true});
 const shared = resource('shared', 'share');
 const local = resource('local', 'cached');
 const other = resource('other', 'isolated');
 for (const entry of [shared, local, other]) await fs.writeFile(path.join(directory,'objects',entry.hash), entry.blob);
 const catalogues = {};
 for (const [entry, name, played] of [[local,'Local',300], [other,'delta',0]]) {
  const catalog = manifest([entry,shared]);
  catalogues[name] = catalog.hash;
  await fs.writeFile(path.join(directory,'manifests',catalog.hash), catalog.bytes);
  await fs.writeFile(path.join(directory,'storage',catalog.hash+'.json'), JSON.stringify({version:1,name,origin:'fixture.invalid/content',played}));
 }
 return {catalogues, local:local.hash, other:other.hash, shared:shared.hash};
}

async function snapshot(directory) {
 const files = await fs.readdir(directory, {recursive:true, withFileTypes:true});
 return Object.fromEntries(await Promise.all(files.filter(file => file.isFile()).map(async file => {
  const absolute = path.join(file.parentPath, file.name);
  return [path.relative(directory, absolute), [sha1(await fs.readFile(absolute)), (await fs.stat(absolute)).mtimeMs]];
 })));
}

async function launchFixture(directory, graphical, probeArgs=[]) {
 const project = path.resolve('godot-client');
 const engine = process.env.NWN_STORAGE_TEST_GODOT ?? path.join(project,'.tools','Godot_v4.7.2-stable_win64.exe');
 const install = process.env.NWN_STORAGE_TEST_INSTALL ?? path.resolve('../FullDecomp/NwnRootInstall');
 const rendering = graphical ? ['--rendering-method','forward_plus','--rendering-driver','vulkan',
  '--position','-32000,-32000','--resolution','1100x720','--audio-driver','Dummy'] : ['--headless'];
 const launch = spawnSync(engine, ['--path',project,...rendering,'--max-fps','60','--log-file',path.join(directory,'fixture.log'),
  '--script','res://tests/native_storage_manager_probe.gd','--',
  '--fixture='+directory,'--install='+install,'--helper='+process.env.NWN_STORAGE_TEST_READER,...(graphical ? ['--graphical'] : []),...probeArgs],
 {env:{...process.env, APPDATA:directory, LOCALAPPDATA:directory}, windowsHide:true, encoding:'utf-8', timeout:55000});
 const evidenceBase = process.env.NWN_STORAGE_TEST_EVIDENCE;
 const evidence = evidenceBase && (probeArgs.includes('--maintenance') ? path.join(evidenceBase,'maintenance') : evidenceBase);
 if (evidence) {
  await fs.mkdir(evidence, {recursive:true});
  for (const name of ['fixture.log','godot-result.json','storage.png']) {
   await fs.copyFile(path.join(directory,name), path.join(evidence,name)).catch(error => {if(error.code!=='ENOENT')throw error;});
  }
 }
 assert.ok(!launch.error, [launch.error?.message,launch.stdout,launch.stderr].filter(Boolean).join('\n'));
 const result = await fs.readFile(path.join(directory,'godot-result.json'),'utf-8').catch(()=>null);
 assert.equal(launch.status, 0, [result,launch.stdout,launch.stderr].filter(Boolean).join('\n'));
 assert.deepEqual(JSON.parse(result).failures, []);
 assert.ok(JSON.parse(result).checks >= 24);
 assert.equal(JSON.parse(result).graphical, graphical);
}

const needsReader = !process.env.NWN_STORAGE_TEST_READER && 'Point NWN_STORAGE_TEST_READER at a built content reader with Storage Manager support';
test('pregame NWSync storage opens and sorts owned installed and client caches', {skip:needsReader}, async t => {
 const directory = await temporary(t);
 const installed = path.join(directory,'installed');
 const cache = path.join(directory,'cache');
 await installedFixture(installed);
 await privateFixture(cache);
 await fs.writeFile(path.join(cache,'storage','a'.repeat(40)+'.json'), JSON.stringify({version:1,played:210}));
 const before = [await snapshot(installed), await snapshot(cache)];
 await launchFixture(directory,process.env.NWN_STORAGE_TEST_GRAPHICAL === '1');
 assert.deepEqual([await snapshot(installed), await snapshot(cache)], before);
});

test('storage confirmation and housekeeping preserve mounted, shared and cross-cache references', {skip:needsReader}, async t => {
 const directory = await temporary(t);
 const installed = path.join(directory,'installed');
 const cache = path.join(directory,'cache');
 const protectedResource = resource('protected','installed');
 const orphanA = resource('orphan_a','abandoned');
 const orphanB = resource('orphan_b','older blob');
 await installedFixture(installed,protectedResource.hash);
 const fixture = await privateFixture(cache);
 await fs.writeFile(path.join(cache,'storage','a'.repeat(40)+'.json'), JSON.stringify({version:1,played:210}));
 for(const entry of [protectedResource,orphanA,orphanB])await fs.writeFile(path.join(cache,'objects',entry.hash),entry.blob);
 await fs.writeFile(path.join(directory,'maintenance.json'),JSON.stringify({...fixture,protected:protectedResource.hash,
  orphans:[orphanA.hash,orphanB.hash],orphanBytes:orphanA.blob.length+orphanB.blob.length}));
 const installedBefore = await snapshot(installed);
 const cacheBefore = await snapshot(cache);
 await launchFixture(directory,false,['--maintenance']);
 const deleted = new Set([`manifests/${fixture.catalogues.Local}`,`storage/${fixture.catalogues.Local}.json`,
  ...[fixture.local,orphanA.hash,orphanB.hash].map(hash => 'objects/'+hash)]);
 const preserved = Object.fromEntries(Object.entries(cacheBefore).filter(([file]) => !deleted.has(file.replaceAll('\\','/'))));
 assert.deepEqual(await snapshot(installed),installedBefore);
 assert.deepEqual(await snapshot(cache),preserved);
});
