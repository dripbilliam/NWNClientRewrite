const fs = require('node:fs/promises');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { installSettingsBroker } = require('./settings-broker.cjs');

const bundle = path.resolve(__dirname, '../../..');
const selectedData = process.env.NWN_PORTABLE_DATA || path.join(bundle, 'Data');
const data = path.isAbsolute(selectedData) ? path.resolve(selectedData) : null;

const args = new Set(process.argv.slice(2));

const priorPreferenceFiles = ['native-options.cfg', 'native-menu-layout.cfg', 'native-character-lobby.cfg'];
const godotProjectDirectory = 'NWN Native Engine Prototype';

async function readImportFile(file) {
 try {
  const stat = await fs.lstat(file);
  if (!stat.isFile() || stat.size > 2 * 1024 * 1024) throw Error('Invalid saved preferences file.');
  return await fs.readFile(file);
 } catch (error) {
  if (error.code === 'ENOENT') return null;
  throw error;
 }
}

async function writeImportFile(file, bytes) {
 const temporary = file + '.' + randomUUID() + '.tmp';
 try {
  await fs.writeFile(temporary, bytes, { flag: 'wx', mode: 0o600 });
  await fs.rename(temporary, file);
 } finally {
  await fs.rm(temporary, { force: true });
 }
}

async function importGamePreferences(roaming, config) {
 const relative = path.join('Godot', 'app_userdata', godotProjectDirectory);
 const source = path.join(roaming, relative);
 const destination = path.join(data, 'Godot', relative);
 const preferences = [];
 for (const name of priorPreferenceFiles) {
  const bytes = await readImportFile(path.join(source, name));
  if (bytes !== null) preferences.push({ name, bytes });
 }
 if (preferences.length === 0) return 0;
 await fs.mkdir(destination, { recursive: true });
 const [prior, selected] = await Promise.all([fs.realpath(source), fs.realpath(destination)]);
 if (prior.toLowerCase() === selected.toLowerCase()) throw Error('Select a separate data folder for the import.');

 for (const item of preferences) item.previous = await readImportFile(path.join(destination, item.name));
 const replaced = preferences.filter(item => item.previous !== null);
 if (replaced.length) {
  const backup = await fs.mkdtemp(path.join(config, 'preferences-before-import-'));
  for (const item of replaced) await fs.writeFile(path.join(backup, item.name), item.previous, { flag: 'wx', mode: 0o600 });
 }
 const updated = [];
 try {
  for (const item of preferences) {
   await writeImportFile(path.join(destination, item.name), item.bytes);
   updated.push(item);
  }
 } catch (error) {
  // Restore prior state when any file in the selected preference set fails.
  for (const item of updated.reverse()) {
   const file = path.join(destination, item.name);
   if (item.previous === null) await fs.rm(file, { force: true });
   else await writeImportFile(file, item.previous);
  }
  throw error;
 }
 return preferences.length;
}

async function importExisting() {
 const roaming = process.env.APPDATA;
 if (!path.isAbsolute(roaming ?? '')) throw Error('Windows roaming profile is unavailable.');
 const config = path.join(data, 'config');
 await fs.mkdir(config, { recursive: true });
 const receipt = path.join(config, 'existing-client-import.json');
 const saved = await readImportFile(receipt);
 const completed = saved === null ? { version: 1 } : JSON.parse(saved.toString('utf8'));
 if (completed?.version !== 1) throw Error('Unknown import record.');
 const report = { preferencesImported: 0, preferencesSkipped: 0, loginsImported: 0, loginsSkipped: 0,
  preferencesAlreadyImported: false, loginsAlreadyImported: false, preferencesUnavailable: false, loginsUnavailable: false };
 if (args.has('--import-preferences')) {
  report.preferencesAlreadyImported = completed.preferences === true;
  if (!report.preferencesAlreadyImported) {
   try {
    report.preferencesImported = await importGamePreferences(roaming, config);
    report.preferencesUnavailable = report.preferencesImported === 0;
   } catch {
    report.preferencesUnavailable = true;
   }
   if (report.preferencesImported) {
    completed.preferences = true;
    await writeImportFile(receipt, JSON.stringify(completed) + '\n');
   }
  }
 }
 if (args.has('--import-login-profiles')) {
  report.loginsAlreadyImported = completed.logins === true;
  if (!report.loginsAlreadyImported) {
   try {
    const { ClientSettings } = await import('../../electron/client_settings.mjs');
    const source = path.join(roaming, 'nwn-model-viewer-research');
    // Use the prior mods location only as the default for an empty portable settings store.
    const prior = await new ClientSettings({ directory: source, initialVersion: 3 }).status();
    const settings = new ClientSettings({ directory: config, initialVersion: 3, modsDirectory: prior.modsDirectory });
    const result = await settings.importProtectedProfiles(source);
    report.loginsImported = result.importedProfiles;
    report.loginsSkipped = result.skippedProfiles;
   } catch {
    report.loginsUnavailable = true;
   }
   if (!report.loginsUnavailable) {
    completed.logins = true;
    await writeImportFile(receipt, JSON.stringify(completed) + '\n');
   }
  }
 }
 process.stdout.write(JSON.stringify(report) + '\n');
}


async function main() {
 if (data === null) throw Error('The launcher must supply an absolute NWNAnalog data directory.');
 if (args.has('--import-existing')) return importExisting();
 const manifest = JSON.parse(await fs.readFile(path.join(bundle, 'manifest.json'), 'utf8'));
 const runtime = manifest?.runtime;
 if (runtime !== 'verified-native' || manifest.renderer !== 'alloy' || manifest.engine !== require('./alloy/gui-runtime.json').sha256)
  throw Error('This preview requires the verified Alloy bundle. The old renderer is unavailable.');
 const config = path.join(data, 'config');
 const [install, userDirectory] = (await fs.readFile(path.join(config, 'folders.txt'), 'utf8')).split(/\r?\n/);
 if (!path.isAbsolute(install ?? '') || !path.isAbsolute(userDirectory ?? '')) throw Error('Set the game and Documents folders in the launcher.');
 const { installedNetworkBuild } = await import('../../electron/installed_network_build.mjs');
 (await installedNetworkBuild(install)).dispose();
 await fs.access(userDirectory);
 const logs = path.join(data, 'logs');
 const sessions = path.join(data, 'sessions');
 const appData = path.join(data, 'Godot');
 for (const directory of [logs, sessions, appData]) await fs.mkdir(directory, { recursive: true });

 const { ClientSettings, defaultModsDirectory } = await import('../../electron/client_settings.mjs');
 const { windowsProfileProtection } = await import('../../electron/windows_profile_protection.mjs');
 const settings = new ClientSettings({
  directory: config,
  initialVersion: 3,
  windowsProtection: windowsProfileProtection(path.join(bundle, 'runtime', 'bin', 'nwn-windows-profile.exe')),
  modsDirectory: await defaultModsDirectory(install),
 });
 const status = await settings.status();
 const run = 'portable-' + randomUUID();
 const flags = ['--performance-runtime=' + runtime];
 if (process.argv.includes('--menu-smoke')) flags.push('--native-headless', '--startup-feature-check');
 else flags.push('--public-servers', '--alloy-renderer');
 const log = await fs.open(path.join(logs, run + '.host.log'), 'wx');
 try {
  const env = {
   ...process.env, APPDATA: appData, LOCALAPPDATA: appData, TEMP: sessions, TMP: sessions,
   NWN_PORTABLE_DATA: data, NWN_PORTABLE_LAUNCHER: path.join(bundle, 'NWNAnalog.exe'),
  };
  const child = spawn(process.execPath, [path.join(__dirname, 'native-session-host.cjs'), '--run=' + run, ...flags], {
   cwd: bundle, windowsHide: true, env, stdio: ['pipe', log.fd, log.fd, 'ipc'],
  });
  const removeBroker = installSettingsBroker(child, settings);
  const closed = new Promise((resolve, reject) => {
   child.once('error', reject);
   child.once('close', code => resolve(code));
  });
  child.stdin.on('error', () => {});
  child.stdin.end(JSON.stringify({ install, userDirectory, settingsDirectory: config, settings: status }));
  try { process.exitCode = (await closed) ?? 1; } finally { removeBroker(); }
 } finally {
  await log.close();
 }
}

main().catch(async error => {
 process.exitCode = 1;
 if (args.has('--import-existing')) {
  console.error('The existing client settings could not be imported.');
  return;
 }
 console.error(error.message);
 if (data === null) return;
 const directory = path.join(data, 'logs');
 await fs.mkdir(directory, { recursive: true });
 await fs.writeFile(path.join(directory, 'startup-error.txt'), error.message + '\n');
}).catch(error => console.error(error.message));
