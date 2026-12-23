import fs from 'node:fs/promises';
import {watch as watchDirectory} from 'node:fs';
import path from 'node:path';

const maximumDirectoryEntries = 4096;
const maximumObservedAssets = 512;
const debounceMilliseconds = 180;
const acceptedAsset = !process.argv.includes('--native-headless')
  ? /^[a-z0-9_-]{1,32}\.(?:tga|dds|ktx|mdl|wok|mtr|txi|ttf)$/i
  : /^[a-z0-9_-]{1,32}\.(?:tga|dds|ktx|mdl|mtr|txi|ttf)$/i;

function ordinaryDirectoryName(directory) {
  return typeof directory === 'string' && directory.length < 1024 && path.isAbsolute(directory) &&
    (process.platform !== 'win32' || /^[a-z]:[\\/]/i.test(directory));
}

async function inspectDirectory(directory) {
  const info = await fs.lstat(directory);
  if (!info.isDirectory() || info.isSymbolicLink()) throw Error('Select an ordinary local asset directory');
  const resolved = await fs.realpath(directory);
  if (!ordinaryDirectoryName(resolved)) throw Error('Select an ordinary local asset directory');
  return resolved;
}

async function assetStamp(directory, name) {
  try {
    const target = path.join(directory, name);
    const details = await fs.lstat(target, {bigint: true});
    if (!details.isFile() || details.isSymbolicLink()) return null;
    return [details.ino, details.size, details.mtimeNs, details.ctimeNs].join(':');
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

async function inventory(directory) {
  const rows = new Map();
  let count = 0;
  for await (const entry of await fs.opendir(directory)) {
    if (++count > maximumDirectoryEntries) throw Error('The watched directory exceeds its entry limit');
    if (!entry.isFile() || !acceptedAsset.test(entry.name)) continue;
    if (rows.size >= maximumObservedAssets) throw Error('The watched directory exceeds its asset limit');
    const stamp = await assetStamp(directory, entry.name);
    if (stamp !== null) rows.set(entry.name, stamp);
  }
  return rows;
}

export class DevelopmentAssetWatcher {
  constructor(send) {
    this.send = send;
    this.watcher = null;
    this.directory = '';
    this.revision = 0;
    this.timer = null;
    this.pending = new Set();
    this.known = new Map();
    this.rescan = false;
    this.flushing = false;
  }

  async watch(directory) {
    this.stop();
    if (!ordinaryDirectoryName(directory)) throw Error('Choose an absolute local asset directory');
    const revision = this.revision;
    const approved = await inspectDirectory(path.resolve(directory));
    if (revision !== this.revision) throw Error('The watch request was superseded');
    try {
      this.directory = approved;
      this.flushing = true;
      this.watcher = watchDirectory(approved, {persistent: false}, (_event, filename) => {
        if (revision !== this.revision) return;
        if (filename === null) this.rescan = true;
        else if (acceptedAsset.test(filename)) this.pending.add(filename);
        if (this.pending.size > maximumObservedAssets) {
          this.pending.clear();
          this.rescan = true;
        }
        if (this.rescan || this.pending.size) this.schedule(revision);
      });
      this.watcher.on('error', () => this.fail(revision, 'The operating system stopped watching the asset directory'));
      const initial = await inventory(approved);
      if (revision !== this.revision) throw Error('The watch request was superseded');
      this.known = initial;
      this.flushing = false;
      if (this.rescan || this.pending.size) this.schedule(revision);
      return {directory: approved, files: [...initial.keys()].sort()};
    } catch (error) {
      if (revision === this.revision) this.stop();
      throw error;
    }
  }

  schedule(revision) {
    if (this.timer || this.flushing) return;
    this.timer = setTimeout(() => {
      this.timer = null;
      this.flush(revision).catch(() => this.fail(revision, 'The watched asset directory could not be read'));
    }, debounceMilliseconds);
    this.timer.unref();
  }

  async flush(revision) {
    if (revision !== this.revision || !this.watcher) return;
    this.flushing = true;
    const directory = this.directory;
    const pending = this.pending;
    const previous = this.known;
    const rescan = this.rescan;
    this.pending = new Set();
    this.rescan = false;
    try {
      if (directory !== await inspectDirectory(directory)) {
        this.fail(revision, 'The watched directory changed location');
        return;
      }
      let updated;
      if (rescan) {
        updated = await inventory(directory);
        for (const [name, stamp] of updated) if (previous.get(name) !== stamp) pending.add(name);
        for (const name of previous.keys()) if (!updated.has(name)) pending.add(name);
      } else {
        updated = new Map(previous);
        for (const name of pending) {
          const stamp = await assetStamp(directory, name);
          if (stamp === null) updated.delete(name);
          else updated.set(name, stamp);
        }
      }
      if (revision !== this.revision) return;
      if (updated.size > maximumObservedAssets) {
        this.fail(revision, 'The watched directory exceeds its asset limit');
        return;
      }
      this.known = updated;
      const files = [...pending].filter(name => previous.has(name) || updated.has(name)).sort();
      if (files.length) this.send({kind: 'development-assets-changed', directory, files});
    } finally {
      if (revision === this.revision) {
        this.flushing = false;
        if (this.rescan || this.pending.size) this.schedule(revision);
      }
    }
  }

  fail(revision, error) {
    if (revision !== this.revision || !this.watcher) return;
    const directory = this.directory;
    this.stop();
    this.send({kind: 'development-assets-changed', directory, files: [], error});
  }

  stop() {
    this.revision++;
    this.watcher?.close();
    this.watcher = null;
    this.directory = '';
    clearTimeout(this.timer);
    this.timer = null;
    this.pending.clear();
    this.known.clear();
    this.rescan = false;
    this.flushing = false;
  }
}
