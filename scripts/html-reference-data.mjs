// Regenerate the sorted lookup data from the cited WHATWG and W3C sources.
import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';

const [entitiesFile, cssFile] = process.argv.slice(2);
assert(entitiesFile && cssFile, 'pass WHATWG entities.json and the W3C CSS Color 4 HTML snapshot');
const entities = Object.entries(JSON.parse(await readFile(entitiesFile, 'utf8')));
assert.equal(entities.length, 2231);
assert(entities.every(([key, value]) => /^&[A-Za-z0-9]+;?$/.test(key)
    && value.characters === String.fromCodePoint(...value.codepoints)));

const css = await readFile(cssFile, 'utf8');
const start = css.indexOf('id="named-colors"');
const end = css.indexOf('id="css-system-colors"', start + 1);
assert(start > 0 && end > start);
const colors = [...css.slice(start, end).matchAll(/<td style="background:([a-z]+)">\s*<td style="background:#([0-9a-f]{6})">/g)];
assert.equal(colors.length, 148);
assert.equal(new Set(colors.map(([, name]) => name)).size, 148);

const entityRows = entities.map(([key, value]) => `${key.slice(1)}\t${value.codepoints.map(cp => cp.toString(16)).join(',')}`);
const colorRows = colors.map(([, name, hex]) => `${name}\t${hex}`);
for (const [filename, rows] of [['html-entities.tsv', entityRows], ['css-colors.tsv', colorRows]]) {
    await writeFile(new URL(`../src/${filename}`, import.meta.url), rows.sort().join('\n') + '\n');
}
