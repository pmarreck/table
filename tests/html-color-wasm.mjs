// The contract-authored CLI fixture also judges both public WASM consumers.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { packRequest } from '../web/engine.mjs';

const fixture = JSON.parse(readFileSync(new URL('./html-color-vectors.json', import.meta.url), 'utf8'));
assert.equal(fixture.schema, 'table-html-color-vectors/v1');
assert.equal(fixture.cases.length, 31);
const decoder = new TextDecoder('utf-8', { fatal: true });
const [ESC, FS, GS, RS, US] = [27, 28, 29, 30, 31].map(value => String.fromCharCode(value));
const escapes = { e: ESC, f: FS, g: GS, r: RS, u: US };
const fromHex = text => new Uint8Array(Buffer.from(text, 'hex'));

function unescape(text) {
    let result = '';
    for (let i = 0; i < text.length; i++) {
        if (text[i] !== ESC) result += text[i];
        else { assert(Object.hasOwn(escapes, text[++i]), 'invalid output IR escape'); result += escapes[text[i]]; }
    }
    return result;
}

// Independent output-only parser for fixed T2 prefix-scoped metadata. Comparing
// resolved channels permits legal metadata placement and key ordering choices.
export function colorCells(bytes) {
    const wire = decoder.decode(bytes);
    assert(wire.startsWith(FS + 'T2'), 'styled output requires fixed FS T2 magic');
    let index = 3;
    function metadata() {
        const properties = Object.create(null);
        if (wire.slice(index, index + 2) !== ESC + '[') return properties;
        const ending = wire.indexOf(ESC + ']', index + 2);
        assert(ending >= 0, 'unterminated output IR metadata');
        const body = wire.slice(index + 2, ending);
        if (body !== '') for (const pair of body.split(RS)) {
            const parts = pair.split(US);
            assert.equal(parts.length, 2, 'invalid output IR key/value separator');
            const [key, raw] = parts;
            assert(!Object.hasOwn(properties, key), 'duplicate output IR metadata');
            const value = unescape(raw);
            if (key === 'c' || key === 'bgc') assert(/^[0-9a-f]{6}$/.test(value), 'output colors must be six lowercase hex digits');
            properties[key] = value;
        }
        index = ending + 2;
        return properties;
    }
    const file = metadata(), cells = [];
    while (wire[index] !== FS) {
        assert.equal(wire[index++], GS, 'missing output IR group opener');
        const group = metadata(), kind = wire[index++];
        assert(kind === 'H' || kind === 'B', 'group type must follow its metadata');
        let rows = 0;
        while (wire[index] === RS) {
            index++; rows++;
            const row = metadata();
            let fields = 0;
            while (wire[index] === US) {
                index++; fields++;
                const cell = metadata(), start = index;
                while (index < wire.length && ![FS, GS, RS, US].includes(wire[index])) {
                    if (wire[index] === ESC) { assert(Object.hasOwn(escapes, wire[index + 1]), 'invalid output IR text escape'); index += 2; }
                    else index++;
                }
                const effective = { text: unescape(wire.slice(start, index)) };
                for (const key of ['c', 'bgc']) {
                    const value = cell[key] ?? row[key] ?? group[key] ?? file[key];
                    if (value !== undefined) effective[key] = value;
                }
                cells.push(effective);
            }
            assert(fields > 0, 'output IR row has no cells');
        }
        assert(rows > 0 && (kind !== 'H' || rows === 1), 'invalid output IR group rows');
    }
    assert.equal(index, wire.length - 1, 'output IR trailing bytes or missing terminator');
    return cells;
}

function options(args) {
    const result = { from: 'auto', to: 'csv', width: 512 };
    for (let i = 0; i < args.length; i++) {
        const key = args[i];
        if (key === '--from') result.from = args[++i];
        else if (key === '--to') result.to = args[++i];
        else if (key === '--color') result.color = args[++i];
        else if (key === '--allow-lossy') result.allowLossy = true;
        else throw new Error(`Unmapped shared HTML/color argument: ${key}`);
    }
    return result;
}

function hasAny(text, choices, words = false) {
    return choices.some(choice => words
        ? new RegExp(`\\b${choice.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\b`).test(text)
        : text.includes(choice));
}

export function assertHtmlColor(engines) {
    // Rejecting controls pin this independent consumer before any guest runs.
    assert.throws(() => colorCells(new TextEncoder().encode(FS + 'T1' + FS)), /fixed FS T2/);
    const malformed = FS + 'T2' + GS + 'B' + RS + US + ESC + '[c' + US + 'f00' + ESC + ']A' + FS;
    assert.throws(() => colorCells(new TextEncoder().encode(malformed)), /six lowercase/);
    const names = new Set();
    for (const test of fixture.cases) {
        assert(!names.has(test.name), 'duplicate HTML/color fixture name'); names.add(test.name);
        const packet = packRequest(fromHex(test.input_hex), options(test.args));
        for (const [index, engine] of engines.entries()) {
            const context = `shared HTML/color ${test.name}, guest ${index}`;
            const result = engine.raw(packet);
            assert.equal(result.ok, !test.error, `${context}: ${result.error}`);
            if (test.error) {
                assert(result.error.length > 0, `${context}: missing diagnostic`);
                assert.equal(decoder.decode(result.bytes), result.error, `${context}: rejection payload contains partial output`);
                const diagnostic = result.error.toLowerCase().replace(/^table:\s*/, '');
                if (test.error_scope) assert(hasAny(diagnostic, test.error_scope), `${context}: missing error scope: ${result.error}`);
                if (test.error_properties) assert(hasAny(diagnostic, test.error_properties, true), `${context}: missing error property: ${result.error}`);
                if (test.error_any) assert(hasAny(diagnostic, test.error_any), `${context}: wrong reason: ${result.error}`);
                continue;
            }
            assert.equal(result.warnings, test.warning_flags, `${context}: warning flags`);
            if (test.output_hex !== undefined) assert.deepEqual(result.bytes, fromHex(test.output_hex), context);
            else if (test.ir_cells) assert.deepEqual(colorCells(result.bytes), test.ir_cells, context);
            else if (test.roundtrip) {
                assert(result.bytes.length > 0, `${context}: empty generated output`);
                if (test.html_output) {
                    const html = decoder.decode(result.bytes).toLowerCase();
                    assert(/<table[\s>]/.test(html), `${context}: no generated table`);
                    for (const forbidden of test.forbidden_markup) assert(!html.includes(forbidden), `${context}: unescaped cell markup`);
                }
                const back = test.roundtrip;
                const restored = engine.convert(result.bytes, options(back.args ?? ['--from', back.from, '--to', back.to]));
                assert(restored.ok, `${context}: generated output cannot be read: ${restored.error}`);
                assert.equal(restored.warnings, 0, `${context}: unexpected roundtrip warning`);
                if (back.ir_cells) assert.deepEqual(colorCells(restored.bytes), back.ir_cells, `${context}: roundtrip`);
                else assert.deepEqual(restored.bytes, fromHex(back.output_hex), `${context}: roundtrip text`);
            } else throw new Error(`${context}: no independent oracle`);
        }
    }
    const mixed = fixture.cases.find(test => test.warning_flags === 2);
    assert(mixed, 'missing mixed-color acceptance source');
    for (const engine of engines) {
        const discarded = engine.convert(fromHex(mixed.input_hex), { ...options(mixed.args), to: 'csv' });
        assert(discarded.ok, discarded.error);
        assert.equal(decoder.decode(discarded.bytes), 'AB\n');
        assert.equal(discarded.warnings, 3, 'mixed and discarded warning bits must coexist');
        const clean = engine.convert('h\nA\n', { from: 'csv', to: 'csv' });
        assert(clean.ok, clean.error);
        assert.equal(clean.warnings, 0, 'warning bits must reset between requests');
    }
    console.log(`Shared HTML/color acceptance: ${fixture.cases.length} vectors and dual/reset warning controls passed for ${engines.length} WASM guests`);
}
