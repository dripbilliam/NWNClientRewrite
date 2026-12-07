import { access, cp, lstat, mkdir, mkdtemp, realpath, rename, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = await realpath(fileURLToPath(new URL('.', import.meta.url)));
const source = join(root, 'site');
const output = join(root, '_site');
const cache = join(root, '.cache');

async function localDirectory(directory, optional = false) {
  let entry;
  try {
    entry = await lstat(directory);
  } catch (error) {
    if (optional && error.code === 'ENOENT') return false;
    throw error;
  }
  if (!entry.isDirectory() || entry.isSymbolicLink() || await realpath(directory) !== directory) {
    throw new Error('Expected a local directory at ' + directory);
  }
  return true;
}

await localDirectory(source);
await access(join(source, 'index.html'));
await localDirectory(output, true);
await mkdir(cache, { recursive: true });
await localDirectory(cache);
const scratch = await mkdtemp(join(cache, 'wiki-build-'));
const staged = join(scratch, 'site');

try {
  await cp(source, staged, {
    recursive: true,
    async filter(input) {
      const entry = await lstat(input);
      if (!entry.isFile() && !entry.isDirectory()) {
        throw new Error('Site inputs must be ordinary files or directories: ' + input);
      }
      return true;
    },
  });
  if (await localDirectory(output, true)) await rm(output, { recursive: true });
  await rename(staged, output);
} finally {
  if (await localDirectory(scratch, true)) await rm(scratch, { recursive: true });
}

console.log('Built wiki/_site from wiki/site.');
