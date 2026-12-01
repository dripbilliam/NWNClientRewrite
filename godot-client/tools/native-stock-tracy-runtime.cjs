const {createHash} = require('node:crypto');
const {createReadStream} = require('node:fs');
const fs = require('node:fs/promises');
const path = require('node:path');

const DEFAULT_PORT = 8086;
const CAPABILITY = 'NWN_STOCK_TRACY_AVAILABLE';
const USER_DIRECTORY = ['Godot', 'app_userdata', 'NWN Native Engine Prototype'];
const MATCHED_BUILDS = [
  {
    baseRecipe: '15327458c71fe739a50ed7ac42f38bb807467cb9db51aaec909a7179f21eb1ff',
    baseExecutable: '0c02b4aacc2028516685c83592ca1b69c618414a96862b6de44f510335e2bf1a',
    receipt: 'd0ddcf1dc829c6fd031f02ec791ef45331ee2fefd6c1f82e70471d5bea6d4697',
    executable: '13dc6c8749ce30fdc35d77445725704637304fb25c5ddccc0d60b03efbeaa425',
    bytes: 92243456,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: 'a66b61d2c8ec94c7a04682f0efd111d20ffbcc3f9f375a025409b3a081e6c0bb',
    baseExecutable: '6faa7372e38d2bb1944cc3ae9b2357f668cc2a7de8327d069331299d65de89e5',
    receipt: 'e797e53dacac0def01d0765a197f2fa3401e7fbc5d0eb9fa02cccd06dfe6eeed',
    executable: '3d314d1f15a3703ebc23fa5eda3ef4685e5e9ca73191bdd3e358dd9fac605a33',
    bytes: 92125184,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '57d523aff0ed2753045d3cb70161fac2b2b3c807414538d15e6fb755a346be01',
    baseExecutable: '12ab01f157a1c95d7293ad56a76ddb715c91656261ea5125d345f3c332fd8d47',
    receipt: '8856013fde36d8d614be88b07d9b7f43e0a3b0adb0dbfbdc7cf0b69e0851654c',
    executable: '516f85fa6ef5b8be0a7bd14b21e5131862342f0c7d852205922ca371f72fa854',
    bytes: 92218368,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: 'dcd1de0c6f0fa75b08de47c8683f47ae6065e73b8ad99e9b507a523e309594bc',
    baseExecutable: 'bcc99145d6e0db2a39b1cf4ac68493e4e6e8cbdb83b42ab98d57273246726377',
    receipt: '663a09cfa2cb34e6af797de28d508d3d09c7c2b600cb2b961b5354b65ed6755d',
    executable: 'f0b1816f2d32f4af61ef96d5ad653d19df1f505a1e60056fdd60eda4c9bb8138',
    bytes: 92243968,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '65924935995a7abc184d99b2e3c090c024bb2956281e5395bc2b1c85cede9270',
    baseExecutable: 'e24167cba3e7dcf317576fe82c7add6f9617afa349af9a137475de9969070a0c',
    receipt: '613fc4614a05f6f3739a63d40222639dade9eac2faebac0ad68375ab6933aa78',
    executable: '799ab5e6ec8df0e71e1d8a70b986fac13e71a28840c34665717660a387ddddbb',
    bytes: 92308480,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '3813480f73f7ac18c59a4440cb4a22e34bb5e931efa00fceccf3f43c765ebff2',
    baseExecutable: '20415ecd83bba8a44782d72298975e4683863480578908133ec975cea05c4dd1',
    receipt: '4988c71622320b3de23a777baba64e29ba7eca67698435a52ee18dcf17066b4b',
    executable: '53fb25ef18e17c20975c24617eeb56f6cca243ebb39cdd97acee8fdc021fd04b',
    bytes: 92310016,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '4d0520325d25fdbb0b5940ef444738c944de68a22ba3fe8888b3b96ff3e8f60a',
    baseExecutable: '602b93c67e8fed8326def3870701dbbe0336b18e1bf0c86c46fd3ae096ddddbb',
    receipt: '8aeba7a9f5862f14f4d7246e5553487a94bbf8665ead5b8606c8da17c751eeec',
    executable: '17576d953f694ea89dfadb5e7915f1c7b61890bde5af5c511e646aff11639232',
    bytes: 92312576,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '4419710b07f83576b1c6bae2acebcdac685561fb3d8a543e74829c1698106bdc',
    baseExecutable: 'be480bc618ea617a5370e06e86fe7cc83a79a49f1f74761872bfbae3164965a0',
    receipt: '5ad7b84a0f4e59677ec0d0d24c7b8fd04ca7b7efc4761079483c7ffdd262e4e4',
    executable: 'e35b148b0c093bdb2becc868a7c7c826d58d3afdd8224169989f0de11d32c6d1',
    bytes: 92312576,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: 'fca7ac4897130f05c38dca0be773741e39fcc419035d4674cafc2295e85b1bdb',
    baseExecutable: 'e917fce93775027bc0c70bc52ce2ed1b11a7471f5b04f616b5b14bf8ea8a6b44',
    receipt: '1d1c82aaaa24e73a7a36659ebaf3958f21fa6bd954ab5ad669764ae57f8f6716',
    executable: 'dab2a185db2ceaab677509f78a50e85ea4d73e9a4a59e9bc32acd6924e2e6837',
    bytes: 92321280,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: 'b78950e2d194f722d63dccb2ae0a3e871129d38b3f0cae6d289697c17a0cb0e2',
    baseExecutable: '5f946b6b2da431b4e0ee117daeb636898c66ad7e94092ea31fdd9c9fedefb8ea',
    receipt: '988b3b0e67fb485e260a7fb3546069089fa7b89767849df6a1f6c542d7225280',
    executable: 'bf5363ff027300e0cc9d73c840d5e8f62963291f2a2a336220a7f10e68888435',
    bytes: 92332544,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '644aeab3be620607139cd938fa72d3408579b416ae5c5ac30eb069471da6c227',
    baseExecutable: 'd23087997bbe4ee1608b7da417018ba12899f47de5b6d80c034787025081d019',
    receipt: 'e6406aa2551205fe128924ce9db81b6a51d887a1d570a4ff2a9413117c0540d6',
    executable: '53614277c6e0e55fef152be071e2b87d5e87d9979fedd589b692c47254621cc5',
    bytes: 92345344,
    version: '0.13.0',
    protocol: 76,
  },
  {
    baseRecipe: '58ee5945cc74ed57e61e7792ad4e83b06f0320b40ce8890f1ed27b52a5398952',
    baseExecutable: '4671b701dbb1efb8361c01e2934393f84fea892d65d6215c9037485d51aefa2a',
    receipt: '74949f63685087f9bb67577ba577b9094e5ca52433456565c1804f106f5b9d70',
    executable: 'da132b6b67e598e74638edf1f312c57b5afad4e81c1f3c7726ec648465504177',
    bytes: 92345856,
    version: '0.13.0',
    protocol: 76,
  },
];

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
  const match = MATCHED_BUILDS.find(build => build.baseRecipe === ordinary.recipeSha256 &&
    build.baseExecutable === ordinary.executableSha256);
  if (!match) return null;
  const directory = path.join(project, '.tools', 'client-runtime', 'tracy', ordinary.recipeSha256);
  const buildReceipt = path.join(directory, 'runtime.json');
  const executable = path.join(directory, 'Godot_client_win64.exe');
  const receipt = await fs.readFile(buildReceipt);
  if (createHash('sha256').update(receipt).digest('hex') !== match.receipt) return null;
  const build = JSON.parse(receipt);
  if (build.baseRecipeSha256 !== ordinary.recipeSha256 || build.baseExecutableSha256 !== ordinary.executableSha256 ||
      build.executableSha256 !== match.executable || build.tracyVersion !== match.version ||
      build.tracyProtocol !== match.protocol) return null;
  const file = await fs.stat(executable);
  if (!file.isFile() || file.size !== match.bytes) return null;
  return { ...ordinary, executable, executableSha256: match.executable, buildReceipt, profiling: 'tracy',
    baseExecutableSha256: ordinary.executableSha256 };
}

async function verifyExecutable(runtime) {
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(runtime.executable)) hash.update(chunk);
  return hash.digest('hex') === runtime.executableSha256;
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
