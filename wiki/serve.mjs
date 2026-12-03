import { createServer } from 'node:http';
import { readFile, realpath } from 'node:fs/promises';
import { extname, isAbsolute, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = await realpath(fileURLToPath(new URL('.', import.meta.url)));
const output = resolve(root, '_site');
if (await realpath(output) !== output) throw new Error('Expected a local wiki/_site directory.');
const port = Number(process.env.WIKI_PORT || 4174);
const base = (process.env.WIKI_BASE || '').replace(/\/$/, '');
if (base && !/^\/(?:[\w.-]+\/)*[\w.-]+$/.test(base)) throw new Error('WIKI_BASE must be a URL path.');
const types = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.webp': 'image/webp',
};

await readFile(resolve(output, 'index.html'));
const server = createServer(async (request, response) => {
  try {
    let pathname = decodeURIComponent(new URL(request.url, 'http://127.0.0.1').pathname);
    if (pathname === base && base) {
      response.writeHead(308, { Location: base + '/' }).end();
      return;
    }
    if (base && !pathname.startsWith(base + '/')) throw new Error('Outside wiki base');
    pathname = pathname.slice(base.length);
    if (pathname.endsWith('/')) pathname += 'index.html';
    const file = await realpath(resolve(output, '.' + pathname));
    const local = relative(output, file);
    if (local === '..' || local.startsWith('..' + sep) || isAbsolute(local)) throw new Error('Outside wiki output');
    const body = await readFile(file);
    response.writeHead(200, {
      'Content-Type': types[extname(file)] || 'application/octet-stream',
      'Cache-Control': 'no-store',
    });
    response.end(request.method === 'HEAD' ? undefined : body);
  } catch {
    response.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' }).end('Not found');
  }
});
server.listen(port, '127.0.0.1', () => {
  console.log('Wiki preview http://127.0.0.1:' + server.address().port + base + '/');
});
