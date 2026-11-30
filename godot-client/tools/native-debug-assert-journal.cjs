const { createWriteStream } = require('node:fs');
const { finished } = require('node:stream/promises');

const SESSION_SITES = new Set([
 'server-application-header-too-short',
 'creature-appearance-body-part-count',
 'server-character-list-class-count',
 'server-message-reader-overflow',
 'server-message-reader-underflow',
 'reliable-frame-checksum-mismatch',
 'server-compressed-message-header-too-short',
 'server-decompressed-message-size-limit',
 'server-message-decompression-failed',
 'server-sound-create-duplicate-object',
 'server-sound-create-no-active-area',
 'server-sound-create-area-mismatch',
]);
const MODULE_SITE = 'duplicate-module-resources-load';

// The host supplies the owned run output and live scope predicates. The sink
// receives only a code-owned site ID from either of its two source boundaries.
function createDebugAssertJournal({ output, report, isCurrent, isPreferenceScope }) {
 const filename = output.replace(/\.json$/i, '') + '.debug-assert.jsonl';
 let active = null;
 let enabled = false;
 let sealed = false;
 let stream = null;
 let done = null;

 function owned(lease) {
  return lease !== null && lease === active && !lease.owner.closed &&
   isCurrent(lease.owner, lease.connection);
 }

 function record(lease, site) {
  if (sealed || !enabled || !owned(lease)) return false;
  const stats = report.debugAssert ??= { queued: 0, dropped: 0, errors: 0 };
  try {
   if (!stream) {
    stream = createWriteStream(filename, { flags: 'wx', mode: 0o600 });
    done = finished(stream).catch(() => { stats.errors++; });
   }
   if (stream.destroyed || stream.writableNeedDrain) {
    stats.dropped++;
    return false;
   }
   stream.write(JSON.stringify({ site }) + '\n');
   stats.queued++;
   return true;
  } catch {
   stats.errors++;
   return false;
  }
 }

 function retire(owner) {
  if (active?.owner !== owner) return;
  const lease = active;
  active = null;
  owner.off('closed', lease.onClose);
  owner.setDebugAssertObserver(null);
 }

 function synchronizeObserver(lease) {
  lease.owner.setDebugAssertObserver(enabled ? site => {
   if (SESSION_SITES.has(site)) record(lease, site);
  } : null);
 }

 function attach(owner, connection) {
  if (sealed || !isCurrent(owner, connection) || owner.closed) return false;
  if (active && (active.owner !== owner || active.connection !== connection)) retire(active.owner);
  if (!active) {
   const lease = { owner, connection, onClose: () => {
    if (active === lease) retire(owner);
   } };
   active = lease;
   owner.once('closed', lease.onClose);
   synchronizeObserver(lease);
  }
  return true;
 }

 return {
  setPreference(owner, connection, value) {
   if (sealed || !isPreferenceScope(connection) || (owner && (!isCurrent(owner, connection) || owner.closed))) return false;
   if (typeof value !== 'boolean') throw new TypeError('Invalid native Debug Assert property');
   const previous = active;
   enabled = value;
   if (owner && !attach(owner, connection)) return false;
   if (active === previous && owned(active)) synchronizeObserver(active);
   return true;
  },
  attach,
  retire,
  acceptNativeScene(connection, site) {
   if (site !== MODULE_SITE || active?.connection !== connection) return false;
   return record(active, site);
  },
  async close() {
   if (!sealed) {
    sealed = true;
    if (active) retire(active.owner);
    if (stream && !stream.writableEnded) stream.end();
   }
   await done;
  },
 };
}

module.exports = { createDebugAssertJournal };
