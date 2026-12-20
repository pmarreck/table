import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";

const formats = ["csv", "tsv", "ndjson", "markdown", "ansi", "html"];
const sample = "City,Item,Qty\nZürich,Pears,8\n東京,Yuzu,120\nBogotá,Limes,34\n";
const options = { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true };

export async function checkReadme({ browser, origin, cli, evidence, failures }) {
    const url = origin + "/table/README.html";
    const desktop = await browser.newContext({ viewport: { width: 1360, height: 900 } });
    const create = async (context, blocked = false) => {
        context.on("request", req => {
            if (req.url().startsWith("data:application/wasm;")) return;
            const endpoint = new URL(req.url());
            if (endpoint.origin !== origin || !endpoint.pathname.startsWith("/table/") || endpoint.search ||
                req.method() !== "GET" || req.postData()) failures.push("Unexpected README request: " + endpoint.pathname);
        });
        await context.addInitScript(() => {
            window.copied = [];
            // Complete each write only when the test grants it. A click need
            // not have reached Elm's outgoing port when Playwright returns.
            Object.defineProperty(navigator, "clipboard", { value: { writeText: text => {
                const grant = window.grantCopy;
                if (!grant) throw Error("Unexpected clipboard write");
                window.grantCopy = null;
                return grant.then(() => window.copied.push(text));
            } } });
        });
        const page = await context.newPage();
        context.on("console", message => {
            if (message.type() === "error" && !(blocked && message.text().includes("net::ERR_FAILED"))) failures.push(message.text());
        });
        page.on("pageerror", error => failures.push(String(error)));
        return page;
    };
    const page = await create(desktop);
    const response = await page.goto(url);
    assert.equal(response.status(), 200, "The Pages artifact must contain README.html");
    const metadataImage = await page.locator('meta[property="og:image"]').getAttribute("content");
    assert.equal(metadataImage, "https://pmarreck.github.io/table/table.png");
    for (const [asset, width, height] of [["table.png", 1200, 630], ["icon.png", 180, 180]]) {
        assert.deepEqual(await page.evaluate(async name => {
            const image = new Image();
            image.src = new URL(name, location.href);
            await image.decode();
            return [image.naturalWidth, image.naturalHeight];
        }, asset), [width, height]);
    }

    assert.equal(await page.locator("#roll-example").count(), 1, "The guide must offer a fresh seeded example");
    assert.match(await page.locator("#roll-example").evaluate(node => getComputedStyle(node, "::before").backgroundImage), /radial-gradient/);
    const native = (input, from, to) => execFileSync(cli, [
        "--from", from, "--to", to, ...(from === "ansi" ? ["--allow-lossy"] : []),
        ...(to === "ansi" ? ["--color", "always", "--terminal-width", "80"] : []),
    ], { input, encoding: "utf8", stdio: "pipe" });
    const ansi = native(sample, "csv", "ansi");
    const plain = ansi.replace(/\x1b\[[\d;]*m/g, "");
    const source = page.locator("#source");
    const result = page.locator("#result");
    const target = page.locator("#target");
    async function copied(selector) {
        const index = await page.evaluate(() => {
            window.grantCopy = new Promise(resolve => { window.finishCopy = resolve; });
            return window.copied.length;
        });
        await page.click(selector);
        await page.waitForFunction(() => window.grantCopy === null);
        assert.equal(await page.evaluate(() => window.copied.length), index);
        await page.evaluate(() => window.finishCopy());
        await page.waitForFunction(n => window.copied.length > n, index);
        return page.evaluate(n => window.copied[n], index);
    }
    const ready = async view => view.waitForSelector("#copy:enabled");
    const fits = async view => assert(await view.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await ready(page);
    await page.waitForSelector("#tty [data-cell]");
    assert.equal(await source.inputValue(), sample);
    assert.equal(await result.textContent(), plain);
    assert.equal(await page.locator("#tty").innerText(), plain.trimEnd());
    const ends = await page.locator("#tty > div > span:last-child").evaluateAll(nodes =>
        nodes.map(node => node.getBoundingClientRect().right));
    assert.equal(ends.length, 7);
    assert(Math.max(...ends) - Math.min(...ends) < 1, "CJK and Latin right borders must agree");
    assert(await target.evaluate(node => document.activeElement === node));
    assert.equal(await page.locator("summary").first().evaluate(node => getComputedStyle(node).cursor), "pointer");
    assert.equal(await page.locator(".open").getAttribute("href"), "./");
    await page.screenshot({ path: resolve(evidence, "readme.png"), fullPage: true });
    await page.keyboard.type("jsonl");
    await page.keyboard.press("Enter");
    await ready(page);
    assert.equal(await result.textContent(), native(sample, "csv", "ndjson"));
    assert.equal(await copied("#copy-command"), "table --to ndjson");
    await target.fill("bad command");
    await target.press("Enter");
    assert.match(await page.textContent("#feedback"), /Enter csv/);
    assert.equal(await page.inputValue("#to"), "ndjson");
    for (const from of formats) {
        await page.selectOption("#from", from);
        await page.click("#sample");
        const input = native(sample, "csv", from);
        assert.equal(await source.inputValue(), input);
        for (const to of formats) {
            await page.selectOption("#to", to);
            await ready(page);
            const expected = native(input, from, to);
            assert.equal(await result.textContent(), expected.replace(/\x1b\[[\d;]*m/g, ""), from + " to " + to);
            assert.equal(await copied("#copy"), expected);
        }
    }
    await page.click("#reset");
    await ready(page);
    assert.match(await page.textContent("#native"), /T1.*City/);
    assert.equal(await page.locator("#intermediate a").last().getAttribute("href"), "https://github.com/pmarreck/printable_binary");
    for (const format of ["markdown", "html"]) {
        await page.selectOption("#to", format);
        await ready(page);
        assert.equal(await page.textContent("#rendered th"), "City");
        assert.match(await page.textContent("#rendered"), /東京/);
        assert.equal(await result.textContent(), native(sample, "csv", format));
    }
    await source.fill('<table style="color:#fff;background-color:#123"><tr><td>&lt;img src=x&gt;</td></tr></table>');
    await ready(page);
    assert.equal(await page.textContent("#rendered td"), "<img src=x>");
    assert.equal(await page.locator("#rendered img").count(), 0);
    assert.equal(await page.locator("#rendered td").evaluate(cell => cell.style.backgroundColor), "rgb(17, 34, 51)");
    assert.match(await page.textContent("#native"), /T2/);
    await page.selectOption("#to", "ansi");
    await page.waitForSelector("#tty [data-cell]");
    assert.match(await page.textContent("#tty"), /<img src=x>/);
    assert(await page.locator("#tty span").evaluateAll(cells => cells.some(cell => cell.style.backgroundColor === "rgb(17, 34, 51)")));
    await source.fill("+---+---+\n| a | b |\n+---+--x+\n");
    await page.waitForSelector("#feedback:not(:empty)");
    assert.match(await page.textContent("#feedback"), /Expected.*CLI.*--visual-glyphs/);
    assert.equal(await page.textContent("#native"), "");
    await checkExamples(page, cli, ready);
    await page.click("#reset");
    await ready(page);
    assert.equal(await target.inputValue(), "");
    await source.fill("x,y\n1\n");
    await page.waitForSelector("#feedback:not(:empty)");
    assert(await page.isDisabled("#copy"));
    assert.equal(await result.textContent(), "");
    await source.fill("a,b\n" + "x".repeat(16384));
    assert.match(await page.textContent("#feedback"), /16 KiB/);
    await source.fill("<table><tr><td>text</td></tr></table>");
    await page.selectOption("#to", "csv");
    await ready(page);
    assert.equal(await page.textContent("#status"), "HTML · 1 column");
    await source.fill("a,b\n<img src=x>,7\n");
    await page.selectOption("#to", "csv");
    await ready(page);
    assert.equal(await result.textContent(), "a,b\n<img src=x>,7\n");
    assert.equal(await page.locator("#demo img").count(), 0);
    await source.fill("name,value\n" + "é,7\n".repeat(60));
    await ready(page);
    assert.match(await page.textContent("#warning"), /40 lines/);
    assert.equal(await copied("#copy"), await source.inputValue());
    await source.fill("stale,edit\n1,2\n");
    await page.click("#reset");
    await ready(page);
    assert.equal(await result.textContent(), plain);
    assert.deepEqual(await page.evaluate(() => [localStorage.length, sessionStorage.length]), [0, 0]);
    await desktop.close();

    const phone = await browser.newContext(options);
    const mobile = await create(phone);
    await mobile.goto(url);
    await mobile.waitForSelector("#tty [data-cell]");
    await fits(mobile);
    assert(await mobile.evaluate(() => document.activeElement === document.body));
    await mobile.screenshot({ path: resolve(evidence, "readme-mobile.png"), fullPage: true });
    await mobile.fill("#source", "値\t数\n雪\t5\n");
    await mobile.selectOption("#to", "ndjson");
    await ready(mobile);
    assert.equal(await mobile.textContent("#result"), '{"値":"雪","数":5}\n');
    await mobile.click("#reset");
    await ready(mobile);
    assert.equal(await mobile.textContent("#result"), plain);
    await mobile.click("#roll-example");
    await ready(mobile);
    assert.match(await mobile.inputValue("#example-seed"), /^0x[0-9a-f]{16}$/);
    await fits(mobile);
    await mobile.goto(url + "#guide");
    await mobile.goBack();
    assert.equal(mobile.url(), url);
    await mobile.goForward();
    assert.equal(mobile.url(), url + "#guide");
    await phone.close();

    const offline = await browser.newContext({ ...options, javaScriptEnabled: false });
    const html = await create(offline);
    await html.goto(url + "#guide");
    await fits(html);
    assert(await html.isVisible("#result"));
    assert.equal(await html.textContent("#result"), plain);
    assert.equal(await html.inputValue("#source"), sample);
    assert.match(await html.textContent("#guide"), /1\.14 ms/);
    assert.match(await html.textContent("#guide"), /\.\/build/);
    const metadata = html.locator("head script#frontmatter[type='application/json']");
    assert.equal(await metadata.count(), 1);
    assert.equal(JSON.parse(await metadata.textContent()).kind, "guide");
    await html.goto(origin + "/table/");
    assert.match(await html.textContent("#app"), /table --to markdown/);
    await offline.close();

    const failure = await browser.newContext(options);
    const fallback = await create(failure, true);
    await failure.route("**/table.wasm", route => route.abort());
    await fallback.goto(url);
    await fallback.waitForSelector("#feedback:not(:empty)");
    assert.equal(await fallback.textContent("#result"), plain);
    assert(await fallback.isDisabled("#copy"));
    await failure.unroute("**/table.wasm");
    await fallback.click("#reset");
    await ready(fallback);
    assert.equal(await fallback.textContent("#result"), plain);
    await failure.close();
    await layouts(browser, origin, evidence, failures, cli);
    await cancellation(browser, origin, failures);
    console.log("README: 36 CLI comparisons, seeded routes and colors, native IR, Markdown/HTML previews, Ghostty alignment, prompt, edits, reset, clipboard, mobile and static fallbacks passed");
}

async function checkExamples(page, cli, ready) {
    const replay = async seed => {
        await page.fill("#example-seed", seed);
        await page.click("#replay-example");
        await ready(page);
        assert.equal(await page.inputValue("#from"), "auto");
        return [await page.inputValue("#source"), await page.inputValue("#to"), await page.textContent("#result")];
    };
    const original = await replay("42");
    const rendered = execFileSync(resolve(cli, "../tsv-to-ansi-table"), [
        "example", "--seed", "42", "--terminal-width", "2000", "--color", "never",
    ], { stdio: "pipe" });
    const tsv = (input, ...args) => execFileSync(cli, ["--to", "tsv", ...args], { input, encoding: "utf8" });
    assert.equal(tsv(original[0]), tsv(rendered, "--allow-lossy"));
    assert.deepEqual(await replay("0x2a"), original);
    await page.click("#roll-example");
    await ready(page);
    const seed = await page.inputValue("#example-seed");
    assert.match(seed, /^0x[0-9a-f]{16}$/);
    const fresh = [await page.inputValue("#source"), await page.inputValue("#to"), await page.textContent("#result")];
    assert.deepEqual(await replay(seed), fresh);
    await page.fill("#example-seed", (2n ** 256n).toString());
    await page.click("#replay-example");
    await page.waitForSelector("#feedback:not(:empty)");
    assert.match(await page.textContent("#feedback"), /seed/);
    assert(await page.isDisabled("#copy"));

    const coverage = await page.evaluate(async () => {
        const { generate } = await import("./examples.mjs");
        const { createEngine } = await import("./engine.mjs");
        const engine = await createEngine(await (await fetch("./table.wasm")).arrayBuffer());
        const routes = new Set(), colors = new Set();
        for (let i = 0; i < 256; ++i) {
            const { input, source, destination, jsonMode, color } = await generate(engine, { seed: String(i) });
            const reply = engine.convert(input, { to: destination, allowLossy: true, width: 2000, jsonMode, color });
            if (!reply.ok || reply.source !== source || source === destination) throw Error(i + " " + source + " -> " + destination + ": " + reply.error);
            routes.add(source + "/" + destination);
            if (source === "html" && destination === "ansi") {
                const colored = input.includes("background-color");
                if (colored !== new TextDecoder().decode(reply.bytes).includes("[48;2;")) throw Error("Color translation at " + i);
                colors.add(colored);
            }
        }
        return [routes.size, colors.size];
    });
    assert.deepEqual(coverage, [formats.length * (formats.length - 1), 2]);
}

async function checkEditor(page, cli, ready) {
    const target = page.locator("#target");
    const input = "city,count,notes\nTromsø,23,\nKyoto,1,open\n";
    const file = async buffer => page.setInputFiles("#file", { name: "rows.csv", mimeType: "text/csv", buffer });
    const run = args => execFileSync(cli, args, { input, encoding: "utf8", stdio: "pipe" });
    await file(Buffer.from(input));
    await page.waitForFunction(value => document.querySelector("#source").value === value, input);
    await ready(page);
    await target.fill("jsXnl");
    await target.press("Home");
    await target.press("ArrowLeft");
    await target.press("ArrowRight");
    await target.press("ArrowRight");
    await target.press("Delete");
    await target.press("End");
    await target.press("ArrowRight");
    await target.press("ArrowLeft");
    await target.press("ArrowLeft");
    await page.keyboard.type("x");
    await target.press("Backspace");
    await page.bringToFront();
    await page.evaluate(() => navigator.clipboard.writeText("o"));
    await target.press("Control+v");
    assert.equal(await target.inputValue(), "jsonl");
    assert.equal(await target.evaluate(node => node.selectionStart), 3);
    await target.press("Enter");
    await ready(page);
    assert.equal(await page.textContent("#result"), run(["--to", "jsonl"]));
    const command = page.locator("#command");
    const args = ["--from", "csv", "--jsonl", "--arrays", "--coerce-empty-to-null"];
    const invalid = [...args, "--keys"];
    await command.fill("table " + invalid.join(" "));
    await command.press("Enter");
    assert.throws(() => run(invalid), error => error.stderr.includes("--keys and --arrays cannot be used together"));
    assert.match(await page.textContent("#feedback"), /--keys and --arrays cannot be used together/);
    assert(await page.isDisabled("#copy"));
    assert.equal(await page.textContent("#result"), "");
    await command.fill("table " + args.join(" "));
    await command.press("Enter");
    await ready(page);
    assert.equal(await page.textContent("#result"), run(args));
    assert.match(await page.textContent("#mode"), /success \(0\)/);
    await file(Buffer.from([255]));
    await page.waitForSelector("#feedback:not(:empty)");
    assert.match(await page.textContent("#feedback"), /UTF-8/);
    await file(Buffer.from("a,b\n" + "é".repeat(8191)));
    await page.waitForFunction(() => document.querySelector("#feedback").textContent.includes("16 KiB"));
    await page.fill("#source", "a,b\n" + "é".repeat(8191));
    await page.waitForFunction(() => document.querySelector("#feedback").textContent.includes("16 KiB"));
    await page.click("#reset");
    await ready(page);
    await page.waitForSelector("#tty [data-cell]");
    assert.equal(await page.locator("#tty :is(textarea,input,canvas,[contenteditable])").count(), 0);
    assert.equal(await page.locator("#tty").evaluate(node => node.tabIndex), -1);
    await page.evaluate(() => window.scrollTo(0, document.querySelector("#demo").offsetTop - 45));
    const y = await page.evaluate(() => scrollY);
    assert(y > 0);
    const first = await page.locator("#tty > div").nth(1).locator("span").nth(2).boundingBox();
    await page.mouse.move(first.x + 1, first.y + first.height / 2);
    await page.mouse.down();
    await page.mouse.move(first.x + first.width * 4 - 1, first.y + first.height / 2, { steps: 8 });
    await page.mouse.up();
    assert.equal(await page.evaluate(() => scrollY), y);
    assert.equal(await page.evaluate(() => getSelection().toString()), "City");
    await page.keyboard.press("Control+c");
    assert.equal(await page.evaluate(() => navigator.clipboard.readText()), "City");
}

async function layouts(browser, origin, evidence, failures, cli) {
    const ctx = await browser.newContext({ viewport: { width: 1360, height: 900 },
        permissions: ["clipboard-read", "clipboard-write"], hasTouch: true });
    ctx.on("console", message => { if (message.type() === "error") failures.push(message.text()); });
    const page = await ctx.newPage();
    page.on("pageerror", error => failures.push(String(error)));
    const ready = view => view.waitForSelector("#copy:enabled");
    const base = origin + "/table/";
    await page.goto(base + "README.html");
    await ready(page);
    await checkEditor(page, cli, ready);
    for (const [path, workspace, input, button] of [["README.html", "#demo", "#source", "#copy"], ["", ".workspace", "#source-input", ".copy"]]) {
        await page.goto(base + path);
        await page.waitForSelector(button + ":enabled");
        assert.deepEqual(await page.evaluate(() => Object.keys(Elm)), ["Main"]);
        const summary = page.locator(".licenses summary");
        await summary.hover();
        assert.equal(await summary.evaluate(node => getComputedStyle(node).cursor), "pointer");
        assert.equal(await summary.evaluate(node => getComputedStyle(node, "::before").cursor), "pointer");
        await summary.focus();
        await summary.press("Enter");
        assert(await page.isVisible(".licenses a"));
        await summary.press("Space");
        assert(!await page.isVisible(".licenses a"));
        await summary.tap();
        assert(await page.isVisible(".licenses a"));
        await summary.tap();
        const source = page.locator(input);
        const previous = await source.inputValue();
        await source.focus();
        for (const [width, height] of [[320, 720], [1360, 900], [3440, 1440]]) {
            await page.setViewportSize({ width, height });
            assert(await source.evaluate(node => document.activeElement === node));
            assert.equal(await source.inputValue(), previous);
            assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), path + " at " + width);
            if (width === 320) {
                const clipped = await page.locator(path ? "#from, #to" : "#source-format, #output-format").evaluateAll(selects =>
                    selects.filter(select => {
                        const style = getComputedStyle(select);
                        const ctx = document.createElement("canvas").getContext("2d");
                        ctx.font = style.font;
                        const text = Math.max(...Array.from(select.options, option => ctx.measureText(option.text).width));
                        return select.clientWidth < text + parseFloat(style.paddingLeft) + parseFloat(style.paddingRight) + 18;
                    }).map(select => select.id));
                assert.deepEqual(clipped, [], "Format labels must fit beside the dropdown arrow");
            }
            if (width > 2000) assert((await page.locator(workspace).boundingBox()).width > 1800);
            await page.evaluate(() => scrollTo(0, 0));
            await page.screenshot({ path: resolve(evidence, (path ? "guide" : "converter") + "-" + width + ".png") });
        }
        await page.evaluate(() => { document.documentElement.style.zoom = "2"; });
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
    await page.goto(base + "README.html#guide");
    await page.reload();
    await ready(page);
    assert.equal(new URL(page.url()).hash, "#guide");
    assert(await page.evaluate(() => document.activeElement.id !== "target"));
    await ctx.close();
}

async function cancellation(browser, origin, failures) {
    const context = await browser.newContext();
    context.on("console", m => { if (m.type() === "error") failures.push(m.text()); });
    const page = await context.newPage();
    page.on("pageerror", error => failures.push(String(error)));
    await page.addInitScript(() => {
        const Native = Worker;
        window.Worker = class extends Native {
            postMessage(message) {
                if (message.input?.startsWith("defer,")) {
                    const deliver = this.onmessage;
                    window.late = () => deliver({ data: { kind: message.kind, token: message.token, ok: false, error: "late failure" } });
                } else if (message.input?.startsWith("malformed,")) {
                    this.onmessage({ data: { kind: message.kind, token: message.token, ok: true, source: 42 } });
                } else super.postMessage(message);
            }
        };
    });
    await page.goto(origin + "/table/README.html");
    await page.waitForSelector("#copy:enabled");
    await page.fill("#source", "defer,value\n1,2\n");
    await page.waitForFunction(() => Boolean(window.late));
    await page.click("#cancel");
    assert.equal(await page.textContent("#status"), "Canceled");
    assert(await page.isDisabled("#copy"));
    await page.click("#reset");
    await page.waitForSelector("#copy:enabled");
    await page.evaluate(() => window.late());
    assert.equal(await page.textContent("#feedback"), "");
    assert.match(await page.textContent("#result"), /City/);
    await page.fill("#source", "malformed,value\n1,2\n");
    await page.waitForSelector("#feedback:not(:empty)");
    assert.match(await page.textContent("#feedback"), /Invalid response/);
    assert(await page.isDisabled("#copy"));
    await page.click("#reset");
    await page.waitForSelector("#copy:enabled");
    await context.close();
}
