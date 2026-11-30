const fs = require('node:fs/promises');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { installSettingsBroker } = require('./settings-broker.cjs');

async function main() {
 const bundle = path.resolve(__dirname, '../../..');
 const data = path.join(bundle, 'Data');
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
 const flags = process.argv.includes('--menu-smoke') ? ['--native-headless', '--startup-feature-check'] : ['--public-servers'];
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
 console.error(error.message);
 const directory = path.resolve(__dirname, '../../../Data/logs');
 await fs.mkdir(directory, { recursive: true });
 await fs.writeFile(path.join(directory, 'startup-error.txt'), error.message + '\n');
}).catch(error => console.error(error.message));
