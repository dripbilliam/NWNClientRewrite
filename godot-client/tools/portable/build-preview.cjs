const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { selectNativeRuntime } = require('../native-engine-runtime.cjs');

const project = path.resolve(__dirname, '../..');
const root = path.dirname(project);
const output = path.join(project, '.cache', 'portable-preview');
const digest = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
const dependencies = /\b(?:from\s*|import\s*\(?\s*|require\s*\(\s*)['"](\.[^'"\r\n]+)['"]/g;
const resourcePaths = /["']res:\/\/([^"'\\\r\n]+)["']/g;
const relativePreloads = /\bpreload\(\s*["']([\w./ -]+\.(?:gd|gdshader|gdshaderinc|tscn|tres|json))["']\s*\)/g;

async function build() {
 const nodeLicence = [path.join(path.dirname(process.execPath), 'LICENSE'), path.join(__dirname, 'node-' + process.version + '-LICENSE.txt')]
  .find(file => fs.existsSync(file));
 if (!nodeLicence) throw Error('The portable package needs the LICENSE distributed with Node.js ' + process.version + '.');
 const runtime = await selectNativeRuntime(project, 'editor', undefined, true);
 const stage = path.join(output, new Date().toISOString().replace(/[:.]/g, '-'));
 const bundle = path.join(stage, 'NWNAnalog');
 const files = new Set();
 function copy(source, relative) {
  if (files.has(relative)) return;
  if (!fs.lstatSync(source).isFile()) throw Error('Expected a regular release file: ' + source);
  const destination = path.join(bundle, relative);
  fs.mkdirSync(path.dirname(destination), { recursive: true });
  fs.copyFileSync(source, destination, fs.constants.COPYFILE_EXCL);
  files.add(relative);
 }
 function write(relative, value) {
  const destination = path.join(bundle, relative);
  fs.mkdirSync(path.dirname(destination), { recursive: true });
  fs.writeFileSync(destination, value, { flag: 'wx' });
  files.add(relative);
 }
 function protocolFile(source) {
  const relative = path.relative(root, source).replaceAll('\\', '/');
  if (!/^(?:electron\/|src\/|godot-client\/tools\/)[\w./-]+\.(?:js|mjs|cjs|json)$/.test(relative) || relative.includes('/../'))
   throw Error('Unexpected host module: ' + relative);
  const destination = 'runtime/' + relative;
  if (files.has(destination)) return;
  copy(source, destination);
  for (const match of fs.readFileSync(source, 'utf8').matchAll(dependencies)) {
   const child = path.resolve(path.dirname(source), match[1]);
   if (child.startsWith(path.join(project, 'tests') + path.sep)) continue;
   if (/\.(?:js|mjs|cjs|json)$/.test(child) && fs.existsSync(child)) protocolFile(child);
  }
 }
 function godotFile(relative) {
  if (!/^[\w./ -]+\.(?:gd|gdshader|gdshaderinc|tscn|tres|json|godot)$/.test(relative) || relative.split('/').includes('..'))
   throw Error('Unexpected project resource: ' + relative);
  const destination = 'runtime/godot-client/' + relative;
  if (files.has(destination)) return;
  const source = path.join(project, relative);
  copy(source, destination);
  if (fs.existsSync(source + '.uid')) copy(source + '.uid', destination + '.uid');
  const contents = fs.readFileSync(source, 'utf8');
  for (const match of contents.matchAll(resourcePaths)) {
   const child = match[1];
   if (/^(?:systems\/|tools\/|tests\/|data\/|[\w-]+\.)/.test(child) &&
       /\.(?:gd|gdshader|gdshaderinc|tscn|tres|json)$/.test(child) && fs.existsSync(path.join(project, child))) godotFile(child);
  }
  if (relative.endsWith('.gd')) {
   for (const match of contents.matchAll(relativePreloads)) {
    const child = path.posix.normalize(path.posix.join(path.posix.dirname(relative), match[1]));
    if (child.startsWith('/')) throw Error('Unexpected absolute preload in ' + relative);
    godotFile(child);
   }
  }
 }
 for (const name of ['tools/portable-bootstrap.cjs', 'tools/native-session-host.cjs']) protocolFile(path.join(project, name));
 for (const name of ['project.godot', 'main.tscn', 'native_session_world.gd', 'tools/native_prework_worker.gd']) godotFile(name);
 write('runtime/package.json', '{"type":"module","private":true}\n');
 write('runtime/godot-client/.godot/extension_list.cfg', 'res://native/particle_kernel.gdextension\nres://native/resource_index.gdextension\n');
 write('runtime/godot-client/.godot/global_script_class_cache.cfg', 'list=[]\n');
 for (const name of [
  'client-runtime-lock.json', 'native/particle_kernel.gdextension', 'native/resource_index.gdextension',
  '.cache/native-kernel/nwn-particle-kernel.dll', '.cache/native-resource-index/nwn-resource-index.dll',
  '.cache/native-window/nwn-window-modes.exe', '.cache/native-window/build-manifest.json',
  'native/window_modes.c', 'tools/build-window-modes.ps1', 'native/CX-LICENSE.txt',
 ]) copy(path.join(project, name), 'runtime/godot-client/' + name);
 for (const name of runtime.stockRendererPatchFiles ?? []) {
  if (!/^native\/engine_patches\/[a-z0-9-]+\.patch$/.test(name)) throw Error('Unexpected verified renderer patch path');
  copy(path.join(project, name), 'runtime/godot-client/' + name);
 }
 const engineHome = 'runtime/engine';
 copy(runtime.executable, engineHome + '/Godot_client_win64.exe');
 copy(runtime.buildReceipt, engineHome + '/runtime.json');
 copy(process.execPath, 'runtime/node/node.exe');
 copy(nodeLicence, 'runtime/node/LICENSE');
 for (const file of ['nwn-network-crypto.exe', 'libhydrogen-LICENSE.txt', 'content-reader/nwn-content-reader.exe', 'content-reader/zstd-LICENSE.txt'])
  copy(path.join(root, 'tooling/native', file), 'runtime/tooling/native/' + file);
 copy(path.join(project, '.tools/native-profile/nwn-windows-profile.exe'), 'runtime/bin/nwn-windows-profile.exe');

 const windows = process.env.SystemRoot ?? 'C:/Windows';
 for (const dir of [engineHome, 'runtime/godot-client/.cache/native-window', 'runtime/bin', 'runtime/tooling/native', 'runtime/tooling/native/content-reader']) {
  for (const dll of ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'])
   copy(path.join(windows, 'System32', dll), dir + '/' + dll);
 }
 const compiler = path.join(windows, 'Microsoft.NET/Framework64/v4.0.30319/csc.exe');
 execFileSync(compiler, [
  '/nologo', '/target:winexe', '/platform:x64', '/optimize+',
  '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll',
  '/out:' + path.join(bundle, 'NWNAnalog.exe'), path.join(__dirname, 'Launcher.cs'), path.join(__dirname, 'DocumentsBackup.cs'),
 ], { stdio: 'inherit' });
 files.add('NWNAnalog.exe');
 copy(path.join(__dirname, 'NWNAnalog.exe.config'), 'NWNAnalog.exe.config');
 copy(path.join(__dirname, 'PREVIEW.txt'), 'README.txt');
 const manifest = [...files].sort().map(file => {
  const bytes = fs.readFileSync(path.join(bundle, file));
  return { path: file, size: bytes.length, sha256: digest(bytes) };
 });
 write('manifest.json', JSON.stringify({ kind: 'portable-windows-preview', engine: runtime.executableSha256, files: manifest }, null, 2) + '\n');
 const zip = path.join(stage, 'NWNAnalog-Windows-x64-preview.zip');
 execFileSync(path.join(windows, 'System32/tar.exe'), ['-a', '-cf', zip, '-C', stage, 'NWNAnalog'], { stdio: 'inherit' });
 console.log(JSON.stringify({ bundle, stage, zip, files: manifest.length, sourceAssetsIncluded: false }));
}

build().catch(error => { console.error(error.stack); process.exitCode = 1; });
