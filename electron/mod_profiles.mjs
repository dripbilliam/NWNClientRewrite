import fs from 'node:fs/promises';
import path from 'node:path';
import {createHash, randomUUID} from 'node:crypto';
import {INSTALLED_PORTRAIT_TYPES} from '../src/resource_archive.js';
import {openPlannedModLayers} from './server_resource_context.mjs';
import {workshopContent} from './workshop_content.mjs';

const maxProfiles = 32;
const maxSources = 512;
const maxLayers = 4096;
const maxDirectoryEntries = 65536;
const maxSettingsBytes = 256 * 1024;
const maxManifestBytes = 16 * 1024;
const maxConflictKeys = 300000;
const maxListedConflicts = 128;
const sourcePattern = /^(?:documents:loose|(?:loose|archive):[\w%.-]{1,240}|workshop:(?:local|\d{1,32}))$/;
const profilePattern = /^[a-z0-9][a-z0-9_-]{0,63}$/;
const archivePattern = /\.(?:hak|erf)$/i;
const emptyState = () => ({active: '', profiles: []});

function sourceId(prefix, name) {
  const normalized = name.toLowerCase();
  const encoded = prefix + ':' + encodeURIComponent(normalized);
  return sourcePattern.test(encoded) ? encoded : prefix + ':sha256-' + createHash('sha256').update(normalized).digest('hex');
}

function isWithin(parent, child) {
  const relative = path.relative(parent, child);
  return relative === '' || (!path.isAbsolute(relative) && relative !== '..' && !relative.startsWith('..' + path.sep));
}

async function safePath(filename, kind, parent) {
  let info;
  try {
    info = await fs.lstat(filename);
  } catch (error) {
    if (error.code === 'ENOENT' || error.code === 'ENOTDIR') return null;
    throw error;
  }
  if (info.isSymbolicLink() || (kind === 'directory' ? !info.isDirectory() : !info.isFile())) return null;
  const resolved = await fs.realpath(filename);
  return !parent || isWithin(parent, resolved) ? resolved : null;
}

async function listDirectory(directory, limit=maxDirectoryEntries) {
  const result = [];
  for await (const entry of await fs.opendir(directory)) {
    if (result.length >= limit) throw Error('Mod directory has too many direct entries');
    result.push(entry);
  }
  return result.sort((a, b) => a.name.localeCompare(b.name, 'en') || (a.name < b.name ? -1 : 1));
}

async function readJson(filename, limit) {
  const handle = await fs.open(filename, 'r');
  try {
    const data = Buffer.alloc(limit + 1);
    const {bytesRead} = await handle.read(data, 0, data.length, 0);
    if (bytesRead > limit) throw Error('Mod metadata exceeds its size limit');
    return JSON.parse(data.toString('utf8', 0, bytesRead).replace(/^\uFEFF/, ''));
  } finally {
    await handle.close();
  }
}

function validateState(value) {
  if (!value || typeof value !== 'object' || !Array.isArray(value.profiles) || value.profiles.length > maxProfiles) {
    throw Error('Invalid mod profile list');
  }
  const profileIds = new Set();
  const profiles = value.profiles.map(profile => {
    if (!profile || typeof profile.id !== 'string' || !profilePattern.test(profile.id) ||
        profileIds.has(profile.id) || typeof profile.name !== 'string' ||
        !profile.name.trim() || profile.name.trim().length > 80 ||
        !Array.isArray(profile.order) || profile.order.length > maxSources) {
      throw Error('Invalid mod profile');
    }
    profileIds.add(profile.id);
    const seen = new Set();
    for (const id of profile.order) {
      if (typeof id !== 'string' || !sourcePattern.test(id) || seen.has(id)) throw Error('Invalid mod priority list');
      seen.add(id);
    }
    return {id: profile.id, name: profile.name.trim(), order: [...profile.order]};
  });
  if (typeof value.active !== 'string' || (value.active && !profileIds.has(value.active))) throw Error('Select an existing mod profile');
  return {active: value.active, profiles};
}

async function archivePaths(directory, boundary) {
  if (!directory) return [];
  const files = [];
  for (const entry of await listDirectory(directory)) {
    if (!entry.isFile() || !archivePattern.test(entry.name)) continue;
    const filename = await safePath(path.join(directory, entry.name), 'file', boundary);
    if (filename) files.push(filename);
  }
  return files;
}

function overlay(directory, portraits = false) {
  return portraits ? {kind: 'overlay', path: directory, types: INSTALLED_PORTRAIT_TYPES, portraitAlias: 'portraits'} :
    {kind: 'overlay', path: directory};
}

async function readBundle(directory, {id, name, kind, enabledByDefault, direct=false, includeArchives=true}) {
  const layers = [];
  const media = {music: [], ambient: []};
  const dirs = await Promise.all(['override', 'portraits', 'hak', 'music', 'ambient'].map(alias =>
    safePath(path.join(directory, alias), 'directory', directory)));
  const [override, portraits, haks, music, ambient] = dirs;
  if (override) layers.push(overlay(override));
  if (direct) layers.push(overlay(directory));
  if (portraits) layers.push(overlay(portraits, true));
  if (includeArchives) {
    const archives = await archivePaths(haks, directory);
    if (kind === 'workshop' && archives.length) name = path.basename(archives[0], path.extname(archives[0])) + ' (' + name + ')';
    for (const archive of archives) layers.push({kind: 'archive', path: archive});
  }
  if (music) media.music.push(music);
  if (ambient) media.ambient.push(ambient);
  let requires = [];
  let error = '';
  try {
    const manifestPath = await safePath(path.join(directory, 'nwnanalog-mod.json'), 'file', directory);
    if (manifestPath) {
      const manifest = await readJson(manifestPath, maxManifestBytes);
      if (!manifest || typeof manifest !== 'object' ||
          (manifest.requires !== undefined && (!Array.isArray(manifest.requires) ||
            manifest.requires.length > maxSources || manifest.requires.some(id => typeof id !== 'string' || !sourcePattern.test(id))))) {
        throw Error('Invalid mod dependency manifest');
      }
      requires = [...new Set(manifest.requires ?? [])];
      if (typeof manifest.name === 'string' && manifest.name.trim()) name = manifest.name.trim().slice(0, 80);
    }
  } catch {
    error = 'The mod dependency manifest could not be read.';
  }
  return {id, name, kind, enabledByDefault, requires, error, layers, media};
}

async function discover(userDirectory, modsDirectory, disabledMods) {
  const sources = new Map();
  const issues = [];
  function add(source) {
    if (!sourcePattern.test(source.id) || sources.has(source.id)) {
      issues.push({sourceId: '', message: 'A mod was skipped because it does not have a unique supported name.'});
      return;
    }
    if (sources.size >= maxSources) throw Error('Too many installed mod sources');
    sources.set(source.id, source);
  }
  const user = userDirectory ? await safePath(path.resolve(userDirectory), 'directory') : null;
  if (user) {
    add(await readBundle(user, {id: 'documents:loose', name: 'Documents loose resources', kind: 'loose', enabledByDefault: true, includeArchives: false}));
    const hakDirectory = await safePath(path.join(user, 'hak'), 'directory', user);
    for (const archive of await archivePaths(hakDirectory, user)) {
      const name = path.basename(archive);
      add({id: sourceId('archive', name), name, kind: 'archive', enabledByDefault: false, requires: [],
        layers: [{kind: 'archive', path: archive}], media: {music: [], ambient: []}});
    }
    const local = await safePath(path.join(user, 'mods'), 'directory', user);
    if (local) {
      for (const entry of await listDirectory(local)) {
        if (entry.isDirectory()) {
          const directory = await safePath(path.join(local, entry.name), 'directory', local);
          if (directory) add(await readBundle(directory, {id: sourceId('loose', entry.name), name: entry.name, kind: 'loose', enabledByDefault: false, direct: true}));
        } else if (entry.isFile() && archivePattern.test(entry.name)) {
          const filename = await safePath(path.join(local, entry.name), 'file', local);
          if (filename) add({id: sourceId('archive', 'mods-' + entry.name), name: entry.name, kind: 'archive',
            enabledByDefault: false, requires: [], layers: [{kind: 'archive', path: filename}], media: {music: [], ambient: []}});
        }
      }
    }
  }
  const workshopRoot = modsDirectory ? await safePath(path.resolve(modsDirectory), 'directory') : null;
  if (workshopRoot) {
    await listDirectory(workshopRoot);
    const workshop = workshopContent(workshopRoot, {disabledMods, metadataLimit: 8 * 1024 * 1024});
    for (const item of await workshop.installedRoots()) {
      const directory = await safePath(item.directory, 'directory', workshopRoot);
      if (!directory) continue;
      add(await readBundle(directory, {id: 'workshop:' + item.id, name: item.id === 'local' ? 'Workshop loose resources' : 'Workshop ' + item.id,
        kind: 'workshop', enabledByDefault: item.enabled, direct: item.id !== 'local'}));
    }
  }
  return {sources, issues};
}

function buildPlan(state, discovered) {
  const {sources} = discovered;
  const issues = [...discovered.issues];
  const profile = state.profiles.find(entry => entry.id === state.active);
  if (!profile) return {plan: null, enabled: null, issues};

  const requested = new Set(profile.order);
  const eligible = new Map();
  const visiting = new Set();
  function resolve(id) {
    if (eligible.has(id)) return eligible.get(id);
    const source = sources.get(id);
    if (!source || source.error || visiting.has(id)) return false;
    visiting.add(id);
    let ready = true;
    for (const dep of source.requires) {
      if (requested.has(dep) && resolve(dep)) continue;
      const dependency = sources.get(dep);
      const message = visiting.has(dep) ? 'Circular dependency: ' + (dependency?.name ?? dep) :
        'Requires an available, enabled ' + (dependency?.name ?? dep) + '.';
      issues.push({sourceId: id, dependency: dep, message});
      ready = false;
    }
    visiting.delete(id);
    eligible.set(id, ready);
    return ready;
  }
  const enabled = new Set();
  const plan = {profileId: profile.id, profileName: profile.name, layers: [], media: {music: [], ambient: []}};
  for (const id of requested) {
    const source = sources.get(id);
    if (!source || source.error) {
      issues.push({sourceId: id, message: source?.error || 'The selected mod is no longer installed.'});
      continue;
    }
    if (!resolve(id)) continue;
    enabled.add(id);
    for (const entry of source.layers) {
      if (plan.layers.length >= maxLayers) throw Error('Mod profile has too many enabled resource layers');
      plan.layers.push({...entry, sourceId: id, label: source.name});
    }
    for (const alias of ['music', 'ambient']) plan.media[alias].push(...source.media[alias]);
  }
  return {plan, enabled, issues};
}

async function inspectConflicts(plan) {
  const result = {conflicts: [], conflictCount: 0, conflictsTruncated: false, issues: []};
  const first = new Map();
  const conflicts = new Map();
  let remaining = maxConflictKeys;
  for (const entry of plan?.layers ?? []) {
    try {
      const [layer] = await openPlannedModLayers({layers: [entry]});
      if (!layer) continue;
      for (const key of layer.resourceKeys()) {
        if (remaining-- === 0) {
          result.conflictsTruncated = true;
          return result;
        }
        const winner = first.get(key);
        if (!winner) {
          first.set(key, entry);
          continue;
        }
        if (winner.sourceId === entry.sourceId) continue;
        let conflict = conflicts.get(key);
        if (!conflict) {
          result.conflictCount++;
          if (result.conflicts.length === maxListedConflicts) {
            result.conflictsTruncated = true;
            conflicts.set(key, {candidates: null});
            continue;
          }
          const separator = key.lastIndexOf(':');
          conflict = {resRef: key.slice(0, separator), type: Number(key.slice(separator + 1)),
            winner: {id: winner.sourceId, name: winner.label}, candidates: [{id: winner.sourceId, name: winner.label}]};
          conflicts.set(key, conflict);
          result.conflicts.push(conflict);
        }
        if (conflict.candidates && !conflict.candidates.some(candidate => candidate.id === entry.sourceId)) {
          conflict.candidates.push({id: entry.sourceId, name: entry.label});
        }
      }
    } catch {
      result.issues.push({sourceId: entry.sourceId, message: 'One of its resource layers could not be inspected.'});
    }
  }
  return result;
}

export class ModProfiles {
  constructor({settingsDirectory, userDirectory, modsDirectory, disabledMods = []}) {
    this.directory = path.resolve(settingsDirectory);
    this.filename = path.join(this.directory, 'mod-profiles.json');
    this.userDirectory = userDirectory;
    this.modsDirectory = modsDirectory;
    this.disabledMods = disabledMods;
  }

  async read() {
    const directory = await safePath(this.directory, 'directory');
    if (!directory) return emptyState();
    const filename = await safePath(this.filename, 'file', directory);
    if (!filename) return emptyState();
    return validateState(await readJson(filename, maxSettingsBytes));
  }

  async plan() {
    const state = await this.read();
    if (!state.active) return null;
    return buildPlan(state, await discover(this.userDirectory, this.modsDirectory, this.disabledMods)).plan;
  }

  async status() {
    const state = await this.read();
    const discovered = await discover(this.userDirectory, this.modsDirectory, this.disabledMods);
    const {plan, enabled, issues} = buildPlan(state, discovered);
    const inspected = await inspectConflicts(plan);
    const requested = new Set(state.profiles.find(profile => profile.id === state.active)?.order);
    return {...state, ...inspected, issues: [...issues, ...inspected.issues],
      available: [...discovered.sources.values()].map(source => ({
        id: source.id, name: source.name, label: source.name, kind: source.kind, requires: source.requires,
        enabled: enabled?.has(source.id) ?? source.enabledByDefault, requested: state.active ? requested.has(source.id) : source.enabledByDefault, enabledByDefault: source.enabledByDefault,
      }))};
  }

  async save(value) {
    const state = validateState(value);
    if (state.active) buildPlan(state, await discover(this.userDirectory, this.modsDirectory, this.disabledMods));
    const data = JSON.stringify(state) + '\n';
    if (Buffer.byteLength(data) > maxSettingsBytes) throw Error('Saved mod profiles exceed their size limit');
    await fs.mkdir(this.directory, {recursive: true});
    const directory = await safePath(this.directory, 'directory');
    if (!directory) throw Error('Mod profile settings directory is unavailable');
    const temporary = path.join(directory, '.mod-profiles-' + randomUUID() + '.tmp');
    try {
      await fs.writeFile(temporary, data, {flag: 'wx', mode: 0o600});
      await fs.rename(temporary, path.join(directory, 'mod-profiles.json'));
    } finally {
      await fs.rm(temporary, {force: true});
    }
    return this.status();
  }

  async reset() {
    return this.save(emptyState());
  }
}
