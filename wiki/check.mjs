import { execFileSync } from 'node:child_process';
import { readFile, readdir, realpath } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = await realpath(fileURLToPath(new URL('.', import.meta.url)));
const output = join(root, '_site');
if (await realpath(output) !== output) {
  throw new Error('Expected a local wiki/_site directory.');
}

async function siteFiles(folder, prefix = '') {
  const names = [];
  for (const entry of await readdir(folder, { withFileTypes: true })) {
    const relative = prefix + entry.name;
    if (entry.isDirectory()) names.push(...await siteFiles(join(folder, entry.name), relative + '/'));
    else if (entry.isFile()) names.push(relative);
    else throw new Error('Unsupported site entry: ' + relative);
  }
  return names;
}

const errors = [];
const files = new Set(await siteFiles(output));
if (!files.has('index.html')) errors.push('Missing index.html');
const pages = new Map();
for (const file of files) {
  if (!file.endsWith('.html')) continue;
  const html = (await readFile(join(output, file), 'utf8'))
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/(<(?:script|style)\b[^>]*>)[\s\S]*?(<\/(?:script|style)\s*>)/gi, '$1$2');
  const ids = new Set();
  const links = [];
  for (const [tag] of html.matchAll(/<[a-z][a-z0-9:-]*(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>/gi)) {
    for (const [, name, double, single, bare] of tag.matchAll(/\s(id|href|src)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+))/gi)) {
      const value = (double ?? single ?? bare).replaceAll('&amp;', '&');
      if (name.toLowerCase() === 'id') {
        if (ids.has(value)) errors.push(file + ' has duplicate ID ' + value);
        ids.add(value);
      } else {
        links.push(value);
      }
    }
  }
  pages.set(file, { ids, links });
}

const base = new URL('https://wiki.invalid/project/');
let linkCount = 0;
for (const [file, page] of pages) {
  for (const link of page.links) {
    if (/^(?:https?:|mailto:)/i.test(link)) continue;
    linkCount += 1;
    try {
      if (link.startsWith('/') || /^[a-z][a-z0-9+.-]*:/i.test(link)) {
        throw new Error('use a page-relative URL');
      }
      const target = new URL(link, new URL(encodeURI(file), base));
      if (target.origin !== base.origin || !target.pathname.startsWith(base.pathname)) {
        throw new Error('points outside the wiki');
      }
      let name = decodeURIComponent(target.pathname.slice(base.pathname.length));
      if (!name || name.endsWith('/')) name += 'index.html';
      if (!files.has(name)) throw new Error('target is missing');
      if (target.hash && pages.has(name) && !pages.get(name).ids.has(decodeURIComponent(target.hash.slice(1)))) {
        throw new Error('anchor is missing');
      }
    } catch (error) {
      errors.push(file + ' → ' + link + ' (' + error.message + ')');
    }
  }
}

if (errors.length) {
  throw new Error(errors.join('\n'));
}
for (const file of files) {
  if (/\.(?:mjs|js)$/i.test(file)) execFileSync(process.execPath, ['--check', join(output, file)], { stdio: 'inherit' });
}
console.log('Checked ' + pages.size + ' pages and ' + linkCount + ' local links/assets.');
