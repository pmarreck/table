// Refresh the GitHub proof from the Nix site on a workstation with Berkeley
// Mono. Only rasterized pixels leave the browser. See docs/usage.md.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [site, cli, directory] = process.argv.slice(2);
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE);
const browser = await chromium.launch({ headless: true });
try {
    const page = await browser.newPage({ viewport: { width: 1200, height: 630 } });
    await page.route("**/*", route => {
        const url = new URL(route.request().url());
        if (url.origin !== "https://example.invalid" || !/^\/[\w.-]+$/.test(url.pathname)) return route.abort();
        const name = url.pathname.slice(1);
        const type = { css: "text/css", html: "text/html", js: "text/javascript", mjs: "text/javascript", wasm: "application/wasm", svg: "image/svg+xml" };
        return route.fulfill({ body: readFileSync(join(site, name)), contentType: type[name.split(".").pop()] ?? "text/plain" });
    });
    await page.goto("https://example.invalid/README.html");
    await page.waitForSelector("#tty [data-cell]");
    const input = await page.inputValue("#source");
    const stdout = execFileSync(cli, ["--to", "ansi", "--color", "always"], { input, encoding: "utf8", stdio: "pipe" });
    assert.equal(await page.innerText("#tty"), stdout.replace(/\x1b\[[\d;]*m/g, "").trimEnd());
    const icon = await page.evaluate(async () => {
        const canvas = document.createElement("canvas");
        canvas.width = canvas.height = 180;
        const logo = document.querySelector(".brand img");
        await logo.decode();
        canvas.getContext("2d").drawImage(logo, 0, 0, 180, 180);
        const terminal = document.querySelector("#tty");
        const command = document.createElement("code");
        command.textContent = "$ " + document.querySelector("#command").value;
        command.style.cssText = 'color:#ffe50a;font:36px "Berkeley Mono",monospace';
        terminal.style.fontSize = "46px";
        document.body.replaceChildren(command, terminal);
        document.body.style.cssText = "margin:0;width:1200px;height:630px;background:#132738;display:grid;place-content:center;gap:32px";
        await document.fonts.ready;
        return canvas.toDataURL().split(",")[1];
    });
    const session = await page.context().newCDPSession(page);
    await session.send("DOM.enable");
    await session.send("CSS.enable");
    const { root } = await session.send("DOM.getDocument");
    const { nodeId } = await session.send("DOM.querySelector", { nodeId: root.nodeId, selector: "#tty > div:nth-child(5)" });
    const { fonts } = await session.send("CSS.getPlatformFontsForNode", { nodeId });
    console.log(fonts);
    assert(fonts.some(font => font.familyName.includes("Berkeley Mono") && !font.isCustomFont));
    await page.screenshot({ path: join(directory, "table.png") });
    writeFileSync(join(directory, "icon.png"), Buffer.from(icon, "base64"));
} finally {
    await browser.close();
}
