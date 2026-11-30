const {createHash} = require('node:crypto');
const {createReadStream} = require('node:fs');
const fs = require('node:fs/promises');
const path = require('node:path');

const DEFAULT_PORT = 8086;
const CAPABILITY = 'NWN_STOCK_TRACY_AVAILABLE';
const USER_DIRECTORY = ['Godot', 'app_userdata', 'NWN Native Engine Prototype'];
const MATCHED_BUILD = {
  baseRecipe: '15327458c71fe739a50ed7ac42f38bb807467cb9db51aaec909a7179f21eb1ff',
  baseExecutable: '0c02b4aacc2028516685c83592ca1b69c618414a96862b6de44f510335e2bf1a',
  receipt: 'd0ddcf1dc829c6fd031f02ec791ef45331ee2fefd6c1f82e70471d5bea6d4697',
  executable: '13dc6c8749ce30fdc35d77445725704637304fb25c5ddccc0d60b03efbeaa425',
  bytes: 92243456,
  version: '0.13.0',
  protocol: 76,
};

function validPort(port) {
  return Number.isInteger(port) && port >= 1 && port <= 65535;
}

function visitVariant(line, state) {
  for (let index = 0; index < line.length; index++) {
    const character = line[index];
    if (state.quoted) {
      if (character === '\\') index++;
      else if (character === '"') state.quoted = false;
      continue;
    }
    if (character === ';') break;
    if (character === '"') state.quoted = true;
    else if ('[{('.includes(character)) state.open.push(character);
    else if (']})'.includes(character) && '[{('.indexOf(state.open.pop()) !== ']})'.indexOf(character)) return false;
  }
  return true;
}

// Read the two canonical scalars written by Godot ConfigFile.save. Descend
// past multiline Variant data without mistaking strings for sections.
function parsePreference(text) {
  const defaults = { enabled: false, port: DEFAULT_PORT };
  const values = { ...defaults };
  const state = { quoted: false, open: [] };
  let section = '';
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (state.quoted || state.open.length) {
      if (!visitVariant(line, state)) return defaults;
      continue;
    }
    const tag = /^\[([^\]]+)\]\s*(?:;.*)?$/.exec(line);
    if (tag) {
      section = tag[1];
      continue;
    }
    if (!visitVariant(line, state)) return defaults;
    if (section !== 'instrumentation.tracy') continue;
    const assignment = /^(enabled|port)\s*=\s*([^;]*?)(?:\s*;.*)?$/.exec(line);
    if (!assignment) continue;
    const [, key, value] = assignment;
    if (key === 'enabled') values.enabled = value === 'true';
    else {
      const parsed = /^-?\d+$/.test(value) ? Number(value) : NaN;
      values.port = validPort(parsed) ? parsed : DEFAULT_PORT;
    }
  }
  return state.quoted || state.open.length ? defaults : values;
}

function preferencePath(appData) {
  return path.join(appData || '.', ...USER_DIRECTORY, 'native-options.cfg');
}

async function readPreference(appData) {
  try {
    return parsePreference(await fs.readFile(preferencePath(appData), 'utf8'));
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    return { enabled: false, port: DEFAULT_PORT };
  }
}

async function installedRuntime(project, ordinary) {
  if (ordinary.recipeSha256 !== MATCHED_BUILD.baseRecipe || ordinary.executableSha256 !== MATCHED_BUILD.baseExecutable) return null;
  const directory = path.join(project, '.tools', 'client-runtime', 'tracy', ordinary.recipeSha256);
  const buildReceipt = path.join(directory, 'runtime.json');
  const executable = path.join(directory, 'Godot_client_win64.exe');
  const receipt = await fs.readFile(buildReceipt);
  if (createHash('sha256').update(receipt).digest('hex') !== MATCHED_BUILD.receipt) return null;
  const build = JSON.parse(receipt);
  if (build.baseRecipeSha256 !== ordinary.recipeSha256 || build.baseExecutableSha256 !== ordinary.executableSha256 ||
      build.executableSha256 !== MATCHED_BUILD.executable || build.tracyVersion !== MATCHED_BUILD.version ||
      build.tracyProtocol !== MATCHED_BUILD.protocol) return null;
  const file = await fs.stat(executable);
  if (!file.isFile() || file.size !== MATCHED_BUILD.bytes) return null;
  return { ...ordinary, executable, executableSha256: MATCHED_BUILD.executable, buildReceipt, profiling: 'tracy',
    baseExecutableSha256: ordinary.executableSha256 };
}

async function verifyExecutable(runtime) {
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(runtime.executable)) hash.update(chunk);
  return hash.digest('hex') === MATCHED_BUILD.executable;
}

async function selectForLaunch(project, ordinary, eligible, appData) {
  const launch = { runtime: ordinary, eligible, available: false, instrumented: false, requested: false,
    port: DEFAULT_PORT, state: 'off' };
  if (!eligible) return { ...launch, state: 'ordinary-runtime' };
  let preference;
  try {
    preference = await readPreference(appData);
  } catch {
    return { ...launch, state: 'preferences-unavailable' };
  }
  launch.requested = preference.enabled;
  launch.port = preference.port;
  let profiled;
  try {
    profiled = await installedRuntime(project, ordinary);
    launch.available = profiled !== null;
    if (!launch.requested) return launch;
    if (profiled && await verifyExecutable(profiled)) {
      return { ...launch, runtime: profiled, instrumented: true, state: 'runtime-selected' };
    }
  } catch {
    if (!launch.requested) return launch;
  }
  return { ...launch, available: false, state: 'runtime-unavailable' };
}

function configureEnvironment(environment, launch) {
  for (const key of Object.keys(environment)) {
    const upper = key.toUpperCase();
    if (upper === CAPABILITY || (launch.eligible && upper.startsWith('TRACY_'))) delete environment[key];
  }
  if (!launch.eligible) return;
  if (launch.available) environment[CAPABILITY] = '1';
  if (launch.instrumented) {
    environment.TRACY_ONLY_LOCALHOST = '1';
    environment.TRACY_PORT = String(launch.port);
  }
}

module.exports = { selectForLaunch, configureEnvironment, parsePreference, preferencePath };
