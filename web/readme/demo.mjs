import { jobs, prompt, copy } from "./controls.mjs";
import { loadTerminal, paint } from "./terminal.mjs";

const byId = id => document.getElementById(id);
const source = byId("source"), from = byId("from"), to = byId("to");
const target = byId("target"), status = byId("status"), feedback = byId("feedback");
const tty = byId("tty"), result = byId("result"), command = byId("command");
const samples = JSON.parse(byId("samples").dataset.rows);
const example = result.textContent;
const terminal = loadTerminal().catch(() => null);
const worker = jobs(new URL("./worker.mjs", import.meta.url), finish, fallback);
let raw, timer, revision = 0;
const visual = "Terminal tables may clip, pad or replace text.";

function fallback() {
    worker.cancel();
    clearTimeout(timer);
    revision++;
    tty.replaceChildren();
    result.textContent = example;
    status.textContent = "Static example";
    byId("mode").textContent = "Example output only";
    byId("copy").disabled = true;
    byId("copy-command").disabled = true;
    feedback.textContent = "Live conversion is unavailable. Showing the original example. Reset to try again.";
}

// @big_o {"function":"demo::finish","id":"readme_preview","n":"result bytes","work":"decoded and previewed bytes","model":"O(n)"}
async function finish(data) {
    if (data.revision !== revision) return;
    const current = revision;
    if (!data.ok) {
        status.textContent = "Check input";
        feedback.textContent = data.error;
        return;
    }
    raw = new TextDecoder().decode(data.raw);
    const ansi = to.value === "ansi";
    const text = ansi ? raw.replace(/\x1b\[[\d;]*m/g, "") : data.display;
    const lines = text.split("\n");
    const truncated = lines.length > 41;
    result.textContent = truncated ? lines.slice(0, 40).join("\n") + "\n" : text;
    const label = from.querySelector(`option[value="${data.source}"]`)?.textContent ?? data.source.toUpperCase();
    status.textContent = label + " · " + data.columns + (data.columns === 1 ? " column" : " columns");
    byId("warning").textContent = [
        truncated && "First 40 lines shown. Copy includes all rows.",
        data.warning, data.source === "ansi" && "Reading ANSI strips padding.",
        ansi && visual,
    ].filter(Boolean).join(" ");
    byId("copy").disabled = false;
    byId("copy-command").disabled = false;
    if (!ansi || !text) return;
    const vt = await terminal;
    if (current !== revision || !vt) return;
    try {
        const preview = raw.split("\n", 41).slice(0, 40).join("\n").replace(/\n$/, "");
        paint(tty, vt, preview, Math.min(40, lines.length - 1));
        // If VT and the converter disagree about width, keep the original text.
        if (tty.innerText !== result.textContent.trimEnd()) tty.replaceChildren();
    } catch { tty.replaceChildren(); }
}

// @big_o {"function":"demo::convert","id":"readme_request","n":"input bytes","work":"bytes encoded","model":"O(n)"}
function convert(immediate = true) {
    clearTimeout(timer);
    revision++;
    raw = "";
    tty.replaceChildren();
    result.textContent = feedback.textContent = "";
    byId("copy").disabled = byId("copy-command").disabled = true;
    byId("mode").textContent = "Local WebAssembly";
    const allowLossy = from.value === "ansi";
    byId("warning").textContent = allowLossy ? "Reading ANSI strips padding." : "";
    command.textContent = ["table", from.value !== "auto" && "--from " + from.value,
        "--to " + to.value, allowLossy && "--allow-lossy", to.value === "ansi" && "--color always"].filter(Boolean).join(" ");
    if (!source.value || source.value.length > 16384 || new TextEncoder().encode(source.value).length > 16384) {
        worker.cancel();
        status.textContent = "Check input";
        feedback.textContent = source.value ? "The demo accepts up to 16 KiB. Try the full converter." : "Paste a table or load a sample.";
        return;
    }
    status.textContent = "Converting…";
    const request = { revision, kind: "convert", input: source.value, options: {
        from: from.value, to: to.value, allowLossy, color: "always",
    } };
    if (immediate) worker.run(request);
    else timer = setTimeout(() => worker.run(request), 100);
}

function activate() {
    document.querySelectorAll("#demo [disabled]").forEach(control => { control.disabled = false; });
    source.readOnly = false;
    from.onchange = to.onchange = () => convert();
    source.oninput = () => convert(false);
    byId("sample").onclick = () => {
        source.value = samples[from.value] ?? samples.csv;
        convert();
    };
    byId("reset").onclick = () => {
        worker.cancel();
        from.value = "auto";
        to.value = "ansi";
        source.value = samples.csv;
        target.value = "";
        convert();
    };
    byId("copy").onclick = event => copy(event.currentTarget, raw, feedback);
    byId("copy-command").onclick = event => copy(event.currentTarget, command.textContent, feedback);
    prompt(byId("prompt"), target, name => {
        const format = name === "jsonl" ? "ndjson" : name;
        if (!Object.hasOwn(samples, format)) {
            feedback.textContent = "Enter csv, tsv, jsonl, markdown or ansi.";
            return false;
        }
        to.value = format;
        convert();
        return true;
    });
    convert();
}
activate();
