import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import assert from "node:assert/strict";

const [markdown, site] = process.argv.slice(2);
const { createEngine } = await import(join(site, "engine.mjs"));
const engine = await createEngine(readFileSync(join(site, "table.wasm")));
const repo = "https://github.com/pmarreck/table/blob/yolo/";
const md = readFileSync(markdown, "utf8");
const proof = md.match(/\n\n([^\n#\[][^]*?)\n\n```sh\n((table --to ansi --color always) <<'CSV'\n([^]*?\n)CSV)\n```/);
assert(proof, "Expected an opening paragraph and the CSV example in README.md");
const [, lead, example, command, sample] = proof;
const body = md.slice(md.indexOf("## Build and run"), md.indexOf("### Preliminary measurements"));
assert(body.startsWith("## Build and run") && body.includes("## Formats and detection"));
const formats = { csv: "CSV", tsv: "TSV", ndjson: "JSON Lines", markdown: "Markdown", ansi: "ANSI" };
const options = Object.entries(formats).map(([key, name]) => `<option value="${key}">${name}</option>`).join("\n");

// @big_o {"function":"guide::html","id":"guide_markdown","n":"Markdown bytes","work":"bytes sent to cmark","model":"O(n)"}
function html(source) {
    return execFileSync("cmark-gfm", [], { input: source, encoding: "utf8" })
        .replaceAll('href="docs/', 'href="' + repo + 'docs/');
}
// @big_o {"function":"guide::escape","id":"guide_escape","n":"code units","work":"character visits","model":"O(n)"}
function escape(text) {
    return text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}

const samples = {};
for (const to of Object.keys(formats)) {
    const reply = engine.convert(sample, { to, color: "always" });
    assert(reply.ok, reply.error);
    samples[to] = new TextDecoder().decode(reply.bytes);
}
assert.equal(samples.csv, sample);
const metadata = { schema: 1, kind: "guide", title: "table", language: "en", sources: [repo + "README.md"] };
const pieces = {
    META: JSON.stringify(metadata).replaceAll("<", "\\u003c"),
    LEAD: html(lead), GUIDE: html(body), EXAMPLE: escape(example), COMMAND: escape(command),
    INPUT: escape(sample), OUTPUT: escape(samples.ansi.replace(/\x1b\[[\d;]*m/g, "")),
    FROM: options, TO: options.replace('value="ansi"', 'selected value="ansi"'),
    SAMPLES: escape(JSON.stringify(samples)).replaceAll('"', "&quot;"),
};
const template = readFileSync(new URL("page.html", import.meta.url), "utf8");
const page = template.replace(/@@([A-Z]+)@@/g, (_, key) => {
    assert(Object.hasOwn(pieces, key), key);
    const value = pieces[key];
    delete pieces[key];
    return value;
});
assert.deepEqual(Object.keys(pieces), []);
writeFileSync(join(site, "README.html"), page);
