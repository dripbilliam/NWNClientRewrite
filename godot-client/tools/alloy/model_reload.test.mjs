import assert from 'node:assert/strict';
import {mkdtemp, realpath, rm, rmdir, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {setTimeout as delay} from 'node:timers/promises';
import {DevelopmentAssetWatcher} from '../../../electron/development_asset_watcher.mjs';

test('the graphical client receives tile model, walkmesh and material changes', async () => {
  const folder = await mkdtemp(join(tmpdir(), 'alloy-reload-'));
  const model = 'ttr01_g01_01.mdl';
  const walkmesh = 'ttr01_g01_01.wok';
  const material = 'ttr01_grass02.mtr';
  const events = [];
  const watcher = new DevelopmentAssetWatcher(message => events.push(message));
  try {
    await writeFile(join(folder, model), 'initial');
    const directory = await realpath(folder);
    assert.deepEqual(await watcher.watch(folder), {directory, files: [model]});
    await writeFile(join(folder, model), 'replacement');
    await writeFile(join(folder, walkmesh), 'external');
    await writeFile(join(folder, material), 'renderhint normaltangents\n');
    // Operating systems may coalesce or split notifications for these writes.
    const changed = new Set();
    for (let attempt = 0; attempt < 100 && changed.size < 3; attempt++) {
      await delay(50);
      for (const event of events.splice(0)) {
        assert.equal(event.kind, 'development-assets-changed');
        assert.equal(event.directory, directory);
        assert.ifError(event.error);
        for (const file of event.files) changed.add(file);
      }
    }
    assert.deepEqual(changed, new Set([model, walkmesh, material]));
  } finally {
    watcher.stop();
    for (const file of [model, walkmesh, material]) await rm(join(folder, file), {force: true});
    await rmdir(folder);
  }
});
