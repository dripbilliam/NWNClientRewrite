const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { parseArgs } = require('node:util');

const { values: options } = parseArgs({
 options: { runtime: { type: 'string' }, workspace: { type: 'string' }, output: { type: 'string' } },
});
const runtimeName = options.runtime ?? 'verified-native';
if (!['verified-native', 'standard'].includes(runtimeName))
 throw Error('Choose --runtime=verified-native (Core E) or explicitly opt in to --runtime=standard.');
const root = path.resolve(options.workspace ?? path.join(__dirname, '../../..'));
const project = path.join(root, 'godot-client');
const output = path.resolve(options.output ?? path.join(project, '.cache', 'portable-preview'));
const bootstrap = path.join(project, 'tools', 'portable-bootstrap.cjs');
const stagedBootstrap = path.join(__dirname, 'portable-bootstrap.cjs');
const runtimeLabel = runtimeName === 'verified-native' ? 'Core E and the accepted movement DLL' : 'Standard engine';
const digest = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
const dependencies = /\b(?:from\s*|import\s*\(?\s*|require\s*\(\s*)['"](\.[^'"\r\n]+)['"]/g;
const resourcePaths = /["']res:\/\/([^"'\\\r\n]+)["']/g;
const relativePreloads = /\bpreload\(\s*["']([\w./ -]+\.(?:gd|gdshader|gdshaderinc|tscn|tres|json))["']\s*\)/g;

async function build() {
 const nodeLicenceName = 'node-' + process.version + '-LICENSE.txt';
 const nodeLicence = [path.join(path.dirname(process.execPath), 'LICENSE'), path.join(__dirname, nodeLicenceName),
  path.join(project, 'tools', 'portable', nodeLicenceName)].find(file => fs.existsSync(file));
 if (!nodeLicence) throw Error('The portable package needs the LICENSE distributed with Node.js ' + process.version + '.');
 const { selectPerformanceRuntime } = require(path.join(project, 'tools', 'native-performance-runtime.cjs'));
 const { selectNativeRuntime } = require(path.join(project, 'tools', 'native-engine-runtime.cjs'));
 const runtime = runtimeName === 'verified-native'
  ? await selectPerformanceRuntime(project, runtimeName)
  : await selectNativeRuntime(project, 'editor', undefined, true);
 const sourceArt = path.join(__dirname, 'launcher-background.png');
 if (!fs.lstatSync(sourceArt).isFile()) throw Error('Expected a regular launcher background PNG.');
 const artHeader = fs.readFileSync(sourceArt).subarray(0, 8);
 if (!artHeader.equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) throw Error('Launcher background is not a PNG.');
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
  const input = source === bootstrap && fs.existsSync(stagedBootstrap) ? stagedBootstrap : source;
  copy(input, destination);
  for (const match of fs.readFileSync(input, 'utf8').matchAll(dependencies)) {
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
   if (/^(?:systems\/|tools\/|data\/|[\w-]+\.)/.test(child) &&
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
  'native/highlight_geometry.gdextension', '.cache/highlight-kernel/nwn-highlight-geometry.dll',
  '.cache/native-kernel/nwn-particle-kernel.dll', '.cache/native-resource-index/nwn-resource-index.dll',
  '.cache/native-window/nwn-window-modes.exe', '.cache/native-window/build-manifest.json',
  'native/window_modes.c', 'tools/build-window-modes.ps1', 'native/CX-LICENSE.txt',
 ]) copy(path.join(project, name), 'runtime/godot-client/' + name);
 for (const name of runtime.stockRendererPatchFiles ?? []) {
  if (!/^native\/engine_patches\/[a-z0-9-]+\.patch$/.test(name)) throw Error('Unexpected verified renderer patch path');
  copy(path.join(project, name), 'runtime/godot-client/' + name);
 }
 const engineHome = runtimeName === 'verified-native' ? 'runtime/godot-client/.tools/native-core' : 'runtime/engine';
 if (runtimeName === 'verified-native') {
  copy(runtime.executable, engineHome + '/' + path.basename(runtime.executable));
  const descriptor = runtime.selectionEvidence.referenceEngineDescriptor.relative;
  copy(path.join(project, descriptor), 'runtime/godot-client/' + descriptor);
  const stagedProject = path.join(bundle, 'runtime', 'godot-client');
  const stagedRuntime = await selectPerformanceRuntime(stagedProject, runtimeName);
  if (stagedRuntime.executableSha256 !== runtime.executableSha256 ||
      JSON.stringify(stagedRuntime.requiredProjectFiles) !== JSON.stringify(runtime.requiredProjectFiles))
   throw Error('Packaged Core E runtime does not match its accepted engine, movement DLL and project file receipts.');
 } else {
  copy(runtime.executable, engineHome + '/Godot_client_win64.exe');
  copy(runtime.buildReceipt, engineHome + '/runtime.json');
 }
 copy(process.execPath, 'runtime/node/node.exe');
 copy(nodeLicence, 'runtime/node/LICENSE');
 for (const file of ['nwn-network-crypto.exe', 'libhydrogen-LICENSE.txt', 'content-reader/nwn-content-reader.exe', 'content-reader/zstd-LICENSE.txt'])
  copy(path.join(root, 'tooling/native', file), 'runtime/tooling/native/' + file);
 copy(path.join(project, '.tools/native-profile/nwn-windows-profile.exe'), 'runtime/bin/nwn-windows-profile.exe');

 const windows = process.env.SystemRoot ?? 'C:/Windows';
 for (const dir of [engineHome, 'runtime/godot-client/.cache/native-window', 'runtime/godot-client/.cache/native-kernel',
  'runtime/godot-client/.cache/native-resource-index', 'runtime/godot-client/.cache/highlight-kernel',
  'runtime/bin', 'runtime/tooling/native', 'runtime/tooling/native/content-reader']) {
  for (const dll of ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'])
   copy(path.join(windows, 'System32', dll), dir + '/' + dll);
 }
 const compiler = path.join(windows, 'Microsoft.NET/Framework64/v4.0.30319/csc.exe');
 execFileSync(compiler, [
  '/nologo', '/target:winexe', '/platform:x64', '/optimize+',
  '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll',
  '/resource:' + sourceArt + ',NWNAnalog.LauncherBackground',
  '/out:' + path.join(bundle, 'NWNAnalog.exe'),
  ...['Launcher.cs', 'DocumentsBackup.cs', 'DocumentsShellBackup.cs'].map(name => path.join(__dirname, name)),
 ], { stdio: 'inherit' });
 files.add('NWNAnalog.exe');
 copy(path.join(project, 'tools', 'portable', 'NWNAnalog.exe.config'), 'NWNAnalog.exe.config');
 write('README.txt', fs.readFileSync(path.join(__dirname, 'PREVIEW.txt'), 'utf8').replace('@PORTABLE_RUNTIME@', runtimeLabel));
 const manifest = [...files].sort().map(file => {
  const bytes = fs.readFileSync(path.join(bundle, file));
  return { path: file, size: bytes.length, sha256: digest(bytes) };
 });
 write('manifest.json', JSON.stringify({ kind: 'portable-windows-preview', runtime: runtimeName, engine: runtime.executableSha256, files: manifest }, null, 2) + '\n');
 const zip = path.join(stage, 'NWNAnalog-Windows-x64-' + (runtimeName === 'verified-native' ? 'Core-E' : 'Standard') + '-preview.zip');
 execFileSync(path.join(windows, 'System32/tar.exe'), ['-a', '-cf', zip, '-C', stage, 'NWNAnalog'], { stdio: 'inherit' });
 console.log(JSON.stringify({ bundle, stage, zip, runtime: runtimeName, files: manifest.length, sourceAssetsIncluded: false }));
}

build().catch(error => { console.error(error.stack); process.exitCode = 1; });
