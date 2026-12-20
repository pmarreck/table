// This ordering is part of seed replay. Never draw a format twice.
export const formats = { csv: "CSV", tsv: "TSV", ndjson: "JSON Lines", markdown: "Markdown", ansi: "ANSI", html: "HTML" };
const palettes = [null, ["#fff", "#12574d"], ["#ffdf85", "#20314e"], ["#502252", "#ffe9c4"]];
const names = Object.keys(formats);
const pairs = names.flatMap(source => names.filter(to => to !== source).map(to => [source, to]));
const invalid = "Enter a seed from 0 to 2²⁵⁶ − 1 in decimal or hexadecimal (0x…).";
let generator;

function freshSeed(previous) {
    const [draw] = crypto.getRandomValues(new BigUint64Array(1));
    const different = /^([0-9]+|0[xX][0-9a-fA-F]+)$/.test(previous) && BigInt(previous) === draw ? draw ^ 1n : draw;
    return "0x" + different.toString(16).padStart(16, "0");
}

// @big_o {"function":"examples::generate","id":"demo_generate","n":"seed bytes","m":"bounded example bytes","work":"encoded bytes","model":"O(n+m)"}
export async function generate(engine, { seed, fresh }) {
    seed = fresh ? freshSeed(seed) : seed.trim();
    if (seed.length > 80 || !/^(?:[0-9]+|0[xX][0-9a-fA-F]+)$/.test(seed)) throw new Error(invalid);
    if (!generator) {
        const response = await fetch(new URL("./examples.wasm", import.meta.url));
        if (!response.ok) throw new Error("Could not load the example generator.");
        generator = (await WebAssembly.instantiate(await response.arrayBuffer(), {})).instance.exports;
    }
    const bytes = new TextEncoder().encode(seed);
    new Uint8Array(generator.memory.buffer, generator.seed_ptr(), bytes.length).set(bytes);
    const index = generator.generate(bytes.length, pairs.length * palettes.length);
    if (index === -1) throw new Error(invalid);
    if (index < 0) throw new Error("Example generation failed.");
    const [source, destination] = pairs[index % pairs.length];
    const palette = palettes[Math.floor(index / pairs.length)];
    const tsv = new Uint8Array(generator.memory.buffer, generator.table_ptr(), generator.table_len());
    const headers = new TextDecoder().decode(tsv.subarray(0, tsv.indexOf(10))).split("\t");
    // The CLI may draw the same header twice. Arrays preserve both columns.
    const jsonMode = new Set(headers).size < headers.length ? "arrays" : "auto";
    const tinted = palette && ["html", "ansi"].includes(source);
    const reply = engine.convert(tsv, { from: "tsv", to: tinted ? "html" : source, width: 2000, color: "never", jsonMode });
    if (!reply.ok) throw new Error(reply.error);
    let input = new TextDecoder().decode(reply.bytes);
    if (tinted) {
        const style = ' style="color:' + palette[0] + ';background-color:' + palette[1] + '"';
        input = input.replace("<tr>", "<tr" + style + ">").replace("<td>", "<td" + style + ">");
        if (source === "ansi") {
            const ansi = engine.convert(input, { from: "html", to: "ansi", width: 2000 });
            if (!ansi.ok) throw new Error(ansi.error);
            input = new TextDecoder().decode(ansi.bytes);
        }
    }
    return { seed, source, destination, jsonMode, input, color: palette ? "always" : "auto" };
}
