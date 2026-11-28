// The same independently authored fixtures drive all four CLIs and both guests.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { packRequest } from '../web/engine.mjs';
const fixture = JSON.parse(readFileSync(new URL('./ndjson-vectors.json', import.meta.url), 'utf8'));
assert.equal(fixture.schema, 'table-ndjson-vectors/v1');
const decoder = new TextDecoder('utf-8', { fatal: true });
function packet(test) {
    const options = { from: 'auto', to: 'csv', width: 512 };
    let flags = 0;
    for (let i = 0; i < test.args.length; i++) {
        const [key, inline] = test.args[i].split('=');
        const value = () => inline ?? test.args[++i];
        if (key === '--from') options.from = value();
        else if (key === '--to') options.to = value();
        else if (key === '--ndjson' || key === '--jsonl' || key === '--json') options.to = 'ndjson';
        else if (key === '--header') options.header = true;
        else if (key === '--no-header') options.header = false;
        else if (key === '--keys') flags |= 16;
        else if (key === '--arrays') flags |= 32;
        else if (key === '--coerce-empty-to-null') flags |= 64;
        else throw new Error(`Unmapped shared CLI argument: ${key}`);
    }
    const bytes = packRequest(new Uint8Array(Buffer.from(test.input_hex, 'hex')), options);
    const view = new DataView(bytes.buffer);
    // Exercise the exported binary ABI directly, including contradictory flags
    // that a dropdown cannot produce. stderr warnings belong to the CLI only.
    view.setUint32(16, view.getUint32(16, true) | flags, true);
    return bytes;
}
function records(bytes) {
    const text = decoder.decode(bytes);
    assert(text === '' || text.endsWith('\n'), 'missing final NDJSON LF');
    if (text === '') return [];
    return text.slice(0, -1).split('\n').map(line => {
        assert(line.startsWith('{') || line.startsWith('['), 'row container required');
        let quoted = false, escaped = false, depth = 0, properties = 0;
        for (const char of line) {
            assert(char.codePointAt(0) >= 32, 'raw control character');
            if (escaped) escaped = false;
            else if (quoted && char === '\\') escaped = true;
            else if (char === '"') quoted = !quoted;
            else if (!quoted) {
                assert(!/\s/.test(char), 'noncompact JSON output');
                if (char === '{' || char === '[') depth++;
                else if (char === '}' || char === ']') depth--;
                else if (char === ':' && depth === 1) properties++;
            }
        }
        const value = JSON.parse(line);
        if (line.startsWith('{')) assert.equal(properties, Object.keys(value).length, 'duplicate output object member');
        return value;
    });
}
export function assertNdjson(engines) {
    // Ordinary JSON.parse silently overwrites duplicate members. This fake
    // successful result must be rejected before semantic equality can hide it.
    const duplicate = { ok: true, bytes: new TextEncoder().encode('{"x":1,"x":1}\n') };
    assert.throws(() => records(duplicate.bytes), /duplicate output object member/);
    for (const test of fixture.cases) {
        const request = packet(test);
        for (const engine of engines) {
            const result = engine.raw(request);
            const context = `shared NDJSON ${test.name}`;
            assert.equal(result.ok, !test.error, `${context}: ${result.error}`);
            if (test.error) {
                assert(result.error.length > 0, `${context}: missing error`);
                if (typeof test.error === 'string') assert(result.error.includes(test.error), `${context}: ${result.error}`);
            } else if (test.output_hex !== undefined) {
                assert.equal(Buffer.from(result.bytes).toString('hex'), test.output_hex, context);
            } else if (test.records) {
                assert.deepEqual(records(result.bytes), test.records, context);
            } else if (test.nested_records) {
                const lines = decoder.decode(result.bytes).split('\n');
                assert.equal(lines[0], 'v', context);
                assert.equal(lines.pop(), '', context);
                assert.deepEqual(lines.slice(1).map(line => JSON.parse(line)), test.nested_records, context);
            } else throw new Error(`${context}: no independent oracle`);
        }
    }
    console.log(`Shared NDJSON acceptance: ${fixture.cases.length} vectors passed for ${engines.length} WASM guests`);
}
