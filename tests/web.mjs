import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFileSync, existsSync } from "node:fs";
import { resolve, extname } from "node:path";
import { execFileSync } from "node:child_process";
const [site, cli, evidence] = process.argv.slice(2);
assert(site && cli && evidence);
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE);
const types = { ".png": "image/png", ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".wasm": "application/wasm", ".svg": "image/svg+xml" };
const server = createServer((request, response) => {
    const pathname = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
    // Exercise project Pages' /table/ subpath, including worker-relative assets.
    if (!pathname.startsWith("/table/")) { response.writeHead(404).end(); return; }
    const file = resolve(site, pathname.slice(7) || "index.html");
    if (!file.startsWith(resolve(site) + "/") || !existsSync(file)) { response.writeHead(404).end(); return; }
    response.writeHead(200, { "Content-Type": types[extname(file)] ?? "text/plain" }).end(readFileSync(file));
});
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
let browser;
const failures = [];
try {
    browser = await chromium.launch({ headless: true, args: ["--no-sandbox"] });
    const { checkReadme } = await import(process.argv[5]);
    await checkReadme({ browser, origin, cli, evidence, failures });
    const context = await browser.newContext({ viewport: { width: 1440, height: 1050 }, acceptDownloads: true });
    // A collecting adapter proves clipboard contents without touching the OS clipboard.
    await context.addInitScript(() => {
        window.copied = [];
        window.sourceEvents = [];
        document.addEventListener("input", event => {
            if (event.target.id === "source-input") window.sourceEvents.push({ tag: event.target.tagName, value: event.target.value, data: event.data, inputType: event.inputType });
        }, true);
        window.transports = [];
        window.lastConversion = null;
        const NativeWorker = window.Worker;
        window.Worker = class extends NativeWorker {
            constructor(...args) {
                super(...args);
                this.addEventListener("message", ({ data }) => {
                    if (data.kind === "convert" && data.ok) window.lastConversion = data;
                });
            }
            postMessage(data, ...rest) {
                window.transports.push({ kind: data.kind, token: data.token, input: data.input, options: data.options });
                return super.postMessage(data, ...rest);
            }
        };
        Object.defineProperty(navigator, "clipboard", { configurable: true, value: { writeText: async text => { window.copied.push(text); } } });
    });
    context.on("console", msg => { if (msg.type() === "error") failures.push(msg.text()); });
    const page = await context.newPage();
    page.on("pageerror", error => failures.push(String(error)));
    context.on("request", request => {
        if (!request.url().startsWith(origin + "/table/") || request.method() !== "GET" || request.postData() !== null || new URL(request.url()).search !== "") failures.push(`Unexpected network request: ${request.method()} ${request.url()}`);
    });
    await page.goto(origin + "/table/");
    assert.equal(await page.locator(".convert").count(), 0);
    const input = page.locator("#source-input");
    const output = page.locator("#result-output");
    async function converted() {
        await page.waitForFunction(() => {
            const request = window.transports.at(-1);
            const reply = window.lastConversion;
            return request?.kind === "convert" && request.token === reply?.token &&
                document.querySelector("#result-output").value === reply.display &&
                document.querySelector(".copy:enabled");
        });
    }
    // Elm schedules click-driven DOM updates on the next animation frame.
    // Require the generator request before looking for its conversion.
    async function generate(selector) {
        const count = await page.evaluate(() => window.transports.length);
        await page.click(selector);
        await page.waitForFunction(index => window.transports[index]?.kind === "example", count);
        await converted();
    }
    async function copied() {
        const before = await page.evaluate(() => window.copied.length);
        await page.locator(".copy").click();
        await page.waitForFunction(n => window.copied.length > n, before);
        return page.evaluate(() => window.copied.at(-1));
    }
    const encoder = new TextEncoder();
    const decoder = new TextDecoder();
    const formats = ["csv", "tsv", "markdown", "ascii", "ansi", "ir", "ndjson", "html"];
    const csv = 'name,value\n界,é\n"A, B",12\n';
    function native(input, from, to) {
        return execFileSync(cli, ["--from", from, "--to", to, ...(["ascii", "ansi"].includes(from) ? ["--allow-lossy"] : []), ...(["ascii", "ansi"].includes(to) ? ["--terminal-width", "80", "--color", "never"] : [])], { input, stdio: ["pipe", "pipe", "pipe"] });
    }
    await converted();
    assert.deepEqual(await page.locator("#output-format option").evaluateAll(nodes => nodes.map(node => node.value).sort()), [...formats].sort());
    assert.deepEqual(await page.locator("#source-format option").evaluateAll(nodes => nodes.map(node => node.value).sort()), ["auto", ...formats].sort());
    await converted();
    assert((await output.inputValue()).includes("| Name"));
    assert.equal(await page.textContent("#rendered th:first-child"), "Name");
    assert.match(await page.textContent("#native"), /T1.*Name/);
    assert.equal(await page.locator("#ir-help a").last().getAttribute("href"), "https://github.com/pmarreck/printable_binary");
    await page.screenshot({ path: resolve(evidence, "desktop.png"), fullPage: true });
    await input.fill(`┌──────┬─────────────┬───────┐
│ Name │ Team        │ Score │
├──────┼─────────────┼───────┤
│ Alex │ Design      │    98 │
│ Sam  │ Engineering │   100 │
│ Yuki │ Research    │    95 │
└──────┴─────────────┴───────┘`);
    const accept = page.getByRole("checkbox", { name: "Accept possible loss" });
    await page.waitForSelector(".lossy.waiting input");
    assert.equal(await accept.evaluate(node => getComputedStyle(node).animationName), "attention");
    assert(await page.locator(".copy").isDisabled());
    assert.equal(await output.inputValue(), "");
    await page.emulateMedia({ reducedMotion: "reduce" });
    assert.equal(await accept.evaluate(node => getComputedStyle(node).animationName), "none");
    assert.match(await page.textContent(".lossy.waiting"), /Check this box to convert/);
    await page.emulateMedia({ reducedMotion: "no-preference" });
    await accept.check();
    await converted();
    assert.equal(await page.locator(".lossy.waiting").count(), 0);
    assert.match(await page.textContent(".fingerprint"), /ANSI/);
    assert.match(await output.inputValue(), /Sam.*Engineering.*100/);
    assert.match(await page.textContent("#result-warnings"), /padding/);
    await page.selectOption("#output-format", "csv");
    await converted();
    assert.equal(await copied(), "Name,Team,Score\nAlex,Design,98\nSam,Engineering,100\nYuki,Research,95\n");
    let cases = 0;
    for (const from of formats) {
        const source = decoder.decode(native(csv, "csv", from));
        await page.locator("#source-format").selectOption("auto");
        await input.fill(source);
        await page.waitForFunction(name => document.querySelector(".fingerprint").textContent.toLowerCase().startsWith(name), from);
        if (["ascii", "ansi"].includes(from)) await accept.check();
        for (const to of formats) {
            await page.locator("#output-format").selectOption(to);
            await converted();
            const actual = encoder.encode(await copied());
            const expected = new Uint8Array(native(source, from, to));
            assert.deepEqual(actual, expected, JSON.stringify({ route: `${from} -> ${to}`, sourceValue: await input.inputValue(), element: await input.evaluate(node => ({ html: node.outerHTML, maxLength: node.maxLength, value: node.value })), events: await page.evaluate(() => window.sourceEvents.slice(-5)), requests: await page.evaluate(() => window.transports.slice(-3)), output: await output.inputValue() }));
            cases++;
        }
    }
    // HTML stays inert textarea content while carrying both color channels.
    const coloredHtml = '<table style="color:#f80;background-color:#123"><tr><th>h</th></tr><tr><td>&lt;img src=x onerror=alert(1)&gt;&amp;copy;</td></tr></table>';
    await page.locator("#source-format").selectOption("auto");
    await input.fill(coloredHtml);
    await page.waitForFunction(() => document.querySelector(".fingerprint").textContent.toLowerCase().startsWith("html"));
    await page.locator("#output-format").selectOption("html");
    await converted();
    const htmlRaw = await copied();
    assert.deepEqual(encoder.encode(htmlRaw), new Uint8Array(native(coloredHtml, "html", "html")));
    assert((await output.inputValue()).includes("<table"));
    assert.equal(await page.locator("img").count(), 0, "HTML output must remain inert");
    assert.equal(await page.textContent("#rendered td"), '<img src=x onerror=alert(1)>&copy;');
    assert.deepEqual(await page.locator("#rendered td").evaluate(cell => [cell.style.color, cell.style.backgroundColor]),
        ["rgb(255, 136, 0)", "rgb(17, 34, 51)"]);
    assert.match(await page.textContent("#native"), /T2/);
    const htmlDownloadPromise = page.waitForEvent("download");
    await page.getByRole("button", { name: "Download result" }).click();
    const htmlDownload = await htmlDownloadPromise;
    assert.equal(htmlDownload.suggestedFilename(), "table.html");
    assert.deepEqual(new Uint8Array(readFileSync(await htmlDownload.path())), encoder.encode(htmlRaw));
    assert(!(await page.locator("#result-warnings").isVisible()));
    await page.locator("#output-format").selectOption("csv");
    await converted();
    assert.equal(await copied(), 'h\n<img src=x onerror=alert(1)>&copy;\n');
    assert.match(await page.locator("#result-warnings").innerText(), /color.*discard/i);
    assert(!(await page.getByRole("alert").count()), "loss warnings must preserve a successful result");
    await page.locator("#output-format").selectOption("ir");
    await converted();
    assert((await copied()).startsWith("\x1cT2"));
    assert(!(await output.inputValue()).includes("\x1b"), "T2 metadata controls need a visible representation");
    assert(!(await page.locator("#result-warnings").isVisible()), "previous color-loss warning must clear");
    await page.screenshot({ path: resolve(evidence, "html-colors.png"), fullPage: true });
    // Both warning bits survive transport together and do not disable copying.
    await page.setInputFiles("#file", { name: "oversized.csv", mimeType: "text/csv", buffer: Buffer.alloc(8 * 1024 * 1024 + 1) });
    await page.getByRole("alert").waitFor();
    assert.match(await page.getByRole("alert").textContent(), /8 MiB/);
    await page.setInputFiles("#file", { name: "cells.html", mimeType: "text/html", buffer: Buffer.from(coloredHtml) });
    await converted();
    assert.equal(await input.inputValue(), coloredHtml);
    await page.locator("#source-format").selectOption("ansi");
    await input.fill('+----+\n| \x1b[31mA\x1b[32mB\x1b[0m |\n+----+\n');
    await accept.check();
    await converted();
    assert.match(await page.locator("#result-warnings").innerText(), /mixed|different|first visible/i);
    assert.doesNotMatch(await page.locator("#result-warnings").innerText(), /discard/i);
    await page.locator("#output-format").selectOption("csv");
    await converted();
    assert.equal(await copied(), "AB\n");
    const bothWarnings = await page.locator("#result-warnings").innerText();
    assert.match(bothWarnings, /mixed|different|first visible/i);
    assert.match(bothWarnings, /color.*discard/i);
    // A scoped HTML rejection replaces any previous output and warning state.
    await page.locator("#source-format").selectOption("html");
    await input.fill('<table><tr><td style="color:#xyz">A</td></tr></table>');
    await page.getByRole("alert").waitFor();
    assert.match(await page.getByRole("alert").innerText(), /color/i);
    assert(await page.locator(".copy").isDisabled());
    assert(!(await page.locator("#result-warnings").isVisible()));
    // JSON Lines controls exercise the same raw WASM output as the CLI.
    await page.locator("#source-format").selectOption("csv");
    await input.fill('name,n,empty\nAlice,2,\n');
    await page.locator("#output-format").selectOption("ndjson");
    assert.equal(await page.locator("#json-row-form").evaluate(node => node.tagName), "SELECT");
    await page.locator("#json-row-form").selectOption("arrays");
    await page.getByRole("checkbox", { name: "Emit null for empty cells" }).check();
    await converted();
    const compact = '["name","n","empty"]\n["Alice",2,null]\n';
    assert.equal(await copied(), compact);
    const jsonDownloadPromise = page.waitForEvent("download");
    await page.getByRole("button", { name: "Download result" }).click();
    const jsonDownload = await jsonDownloadPromise;
    assert.equal(jsonDownload.suggestedFilename(), "table.jsonl");
    assert.equal(readFileSync(await jsonDownload.path(), "utf8"), compact);
    await page.screenshot({ path: resolve(evidence, "ndjson.png"), fullPage: true });
    await page.locator("#json-row-form").selectOption("keys");
    await page.locator("#header-mode").selectOption("data");
    await page.getByRole("alert").waitFor();
    assert((await page.getByRole("alert").innerText()).includes("--keys requires header data"));
    assert(await page.locator(".copy").isDisabled());
    await page.locator("#header-mode").selectOption("header");
    await converted();
    assert.equal(await copied(), '{"name":"Alice","n":2,"empty":null}\n');
    await page.locator("#json-row-form").selectOption("auto");
    await page.getByRole("checkbox", { name: "Emit null for empty cells" }).uncheck();
    await page.locator("#source-format").selectOption("auto");
    await input.fill('["h","v"]\n["x",2]\n');
    await page.waitForFunction(() => document.querySelector(".fingerprint").textContent.startsWith("NDJSON"));
    await page.locator("#header-mode").selectOption("data");
    await converted();
    assert.equal(await copied(), '["h","v"]\n["x",2]\n');
    await page.locator("#header-mode").selectOption("header");
    await converted();
    assert.equal(await copied(), '{"h":"x","v":2}\n');
    await page.locator("#source-format").selectOption("ndjson");
    await input.fill('{"a":1}\n{"b":2}\n');
    await page.getByRole("alert").waitFor();
    assert((await page.getByRole("alert").innerText()).includes("keys differ between rows"));
    await page.locator("#source-format").selectOption("csv");
    await input.fill(csv);
    await page.locator("#output-format").selectOption("ir");
    await converted();
    const raw = await copied();
    assert(raw.startsWith("\x1cT1"));
    assert(!(await output.inputValue()).includes("\x1c"));
    assert((await page.locator("#ir-legend").innerText()).includes("FS"));
    const irHelp = page.locator("#ir-help");
    assert.match(await irHelp.innerText(), /T1 carries table data\. T2 adds metadata/);
    assert.equal(await irHelp.getByRole("link", { name: "Read the IR format specification" }).getAttribute("href"), "https://github.com/pmarreck/table/blob/yolo/docs/intermediate-format.md");
    const downloadPromise = page.waitForEvent("download");
    await page.getByRole("button", { name: "Download result" }).click();
    const download = await downloadPromise;
    assert.equal(download.suggestedFilename(), "table.ir");
    assert.deepEqual(new Uint8Array(readFileSync(await download.path())), encoder.encode(raw));
    await page.screenshot({ path: resolve(evidence, "ir.png"), fullPage: true });
    // A changed source must immediately invalidate the independently held raw result.
    await input.fill("a,b\n1,2\n");
    assert(await page.locator(".copy").isDisabled());
    await page.locator("#source-format").selectOption("auto");
    await input.fill("single\ncolumn\n");
    await page.getByRole("alert").waitFor();
    assert(await page.locator('.copy').isDisabled());
    await page.locator("#source-format").selectOption("csv");
    await converted();
    assert(!(await page.getByRole("alert").count()));
    await page.locator("#header-mode").selectOption("data");
    await converted();
    assert.deepEqual(encoder.encode(await copied()), new Uint8Array(execFileSync(cli, ["--from", "csv", "--to", "ir", "--no-header"], { input: "single\ncolumn\n" })));
    await page.locator("#header-mode").selectOption("header");
    // Rendering options are actual selects, passed to the pure WASM renderer.
    await input.fill(csv);
    await page.locator("#output-format").selectOption("ansi");
    await page.locator(".options > summary").click();
    assert.equal(await page.locator("#alignment").evaluate(node => node.tagName), "SELECT");
    await page.locator("#alignment").selectOption("right");
    await page.locator("#color").selectOption("always");
    await page.locator("#table-width").fill("50");
    await converted();
    assert((await copied()).includes("\x1b["));
    assert(!(await output.inputValue()).includes("\x1b"));
    await page.locator("#column-1-width-mode").selectOption("fixed");
    await page.locator("#column-1-align").selectOption("center");
    await converted();
    await page.locator("#table-width").fill("");
    await page.locator("#output-format").selectOption("csv");
    await converted();
    // HTML remains inert textarea data.
    await page.locator("#output-format").selectOption("csv");
    await input.fill('a,b\n"</textarea><img src=x onerror=alert(1)>",42\n');
    await converted();
    assert((await output.inputValue()).includes("</textarea><img"));
    assert.equal(await page.locator("img").count(), 0);
    await page.selectOption("#source-format", "auto");
    await input.fill("┌───┬───┐\n│ a ! b │\n└───┴───┘\n");
    await page.getByRole("alert").waitFor();
    assert.match(await page.getByRole("alert").innerText(), /┌.*┬.*│.*CLI.*--visual-glyphs/);
    assert(await page.locator(".copy").isDisabled());
    await page.fill("#example-seed", "42");
    await generate("#replay-example");
    assert.equal(await page.inputValue("#source-format"), "auto");
    assert.match(await input.inputValue(), /quarterly optimism/);
    const replay = [await input.inputValue(), await page.inputValue("#output-format"), await copied()];
    await generate("#roll-example");
    assert.match(await page.inputValue("#example-seed"), /^0x[0-9a-f]{16}$/);
    await page.fill("#example-seed", "42");
    await generate("#replay-example");
    assert.deepEqual([await input.inputValue(), await page.inputValue("#output-format"), await copied()], replay);
    await page.evaluate(() => { navigator.clipboard.writeText = async () => { throw new Error("blocked"); }; });
    await page.locator(".copy").click();
    await page.getByRole("alert").waitFor();
    assert((await page.getByRole("alert").innerText()).includes("Clipboard access was blocked"));
    // Fresh mobile context tests touch layout and its own worker initialization.
    const mobile = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
    mobile.on("console", msg => { if (msg.type() === "error") failures.push(msg.text()); });
    const mobilePage = await mobile.newPage();
    mobilePage.on("pageerror", error => failures.push(String(error)));
    await mobilePage.goto(origin + "/table/");
    await mobilePage.waitForFunction(() => !document.querySelector(".copy").disabled);
    assert((await mobilePage.locator("#result-output").inputValue()).includes("| Name"));
    assert(await mobilePage.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "Mobile page overflows horizontally");
    await mobilePage.screenshot({ path: resolve(evidence, "mobile.png"), fullPage: true });
    await mobilePage.locator("#output-format").selectOption("ndjson");
    await mobilePage.locator("#json-row-form").selectOption("arrays");
    await mobilePage.waitForFunction(() => !document.querySelector(".copy").disabled);
    assert((await mobilePage.locator("#result-output").inputValue()).startsWith('["Name","Team","Score"]\n'));
    assert(await mobilePage.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "Mobile JSON controls overflow horizontally");
    await mobilePage.screenshot({ path: resolve(evidence, "mobile-ndjson.png"), fullPage: true });
    await mobilePage.locator("#output-format").selectOption("html");
    await mobilePage.waitForFunction(() => !document.querySelector(".copy").disabled);
    assert((await mobilePage.locator("#result-output").inputValue()).includes("<table"));
    assert(await mobilePage.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "Mobile HTML output overflows horizontally");
    await mobilePage.screenshot({ path: resolve(evidence, "mobile-html.png"), fullPage: true });
    assert.equal(await mobilePage.locator(".github-link").getAttribute("href"), "https://github.com/pmarreck/table");
    assert.equal(await mobilePage.getByRole("link", { name: "Interactive guide" }).getAttribute("href"), "./README.html");
    await mobile.close();
    await context.close();
    assert.deepEqual(failures, []);
    console.log(`Elm browser conformance: ${cases} conversion routes, fingerprinting, controls, raw IR/HTML copy/download, color warnings, stale output, clipboard refusal, inert HTML, local-only requests and mobile layout passed`);
} finally {
    await browser?.close();
    await new Promise(resolve => server.close(resolve));
}
