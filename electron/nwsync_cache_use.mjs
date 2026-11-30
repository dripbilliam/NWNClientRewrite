import fs from 'node:fs/promises';
import path from 'node:path';
import {randomUUID} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';

function live(pid) {
 try { process.kill(pid, 0); return true; }
 catch (error) { return error.code !== 'ESRCH'; }
}

// The Godot maintenance owner follows the same protocol. Each owner publishes
// its unique marker before checking for conflicts. A writer that already
// entered can finish while a newly registered reader is waiting outside it.
export async function acquireNWSyncCacheUse(cache, signal) {
 const directory = path.join(cache, 'storage-leases');
 await fs.mkdir(directory, {recursive:true});
 const marker = path.join(directory, `read-${process.pid}-${randomUUID().replaceAll('-', '')}`);
 await fs.mkdir(marker);
 const release = async () => { await fs.rmdir(marker).catch(() => {}); };
 try {
  const deadline = Date.now() + 30000;
  for (;;) {
   signal.throwIfAborted();
   const entries = await fs.readdir(directory, {withFileTypes:true});
   const writer = entries.some(entry => {
    const match = entry.isDirectory() && /^write-([1-9][0-9]{0,9})-[0-9a-f]{32}$/.exec(entry.name);
    return match && +match[1] <= 0x7fffffff && live(+match[1]);
   });
   if (!writer) return release;
   if (Date.now() >= deadline) throw Error('Client NWSync cache maintenance is in progress');
   await delay(100, undefined, {signal});
  }
 } catch (error) {
  await release();
  throw error;
 }
}
