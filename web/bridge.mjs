import { previewRows } from "./presentation.mjs";

const samples = document.getElementById("samples")?.dataset.rows ?? null;
if (samples !== null) await import("./terminal.mjs").catch(() => null);
const flags = { revision: "@TABLE_BUILD_REVISION@", samples, preview: document.getElementById("result")?.textContent ?? "" };
const { ports } = Elm.Main.init({ node: document.getElementById("app"), flags });
let worker, pending, timer, result;
let version = 0;
const send = reply => ports.fromEngine.send(reply);
const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

function cancel() {
    clearTimeout(timer);
    worker?.terminate();
    worker = pending = undefined;
}

function unavailable(error) {
    cancel();
    send({ kind: "ready", token: version, ok: false, error });
}

// The worker owns the WASM instance. A superseded in-flight job loses both
// its instance and its reply channel. Completed instances can be reused.
function run(request) {
    pending = request;
    timer = setTimeout(() => {
        cancel();
        send({ kind: request.kind === "start" ? "ready" : request.kind, token: request.token,
            ok: false, error: "The worker took too long. Reset or try a smaller table." });
    }, 8000);
    try {
        if (!worker) {
            const current = new Worker(new URL("./worker.mjs", import.meta.url), { type: "module" });
            worker = current;
            current.onerror = current.onmessageerror = () => {
                if (worker === current) unavailable("The engine could not start. Reset to try again.");
            };
            current.onmessage = ({ data }) => {
                if (worker !== current || !pending) return;
                if (data?.kind === "ready") {
                    if (!data.ok) return unavailable(data.error || "The engine could not load.");
                    if (pending.kind !== "start") return;
                    clearTimeout(timer);
                    pending = undefined;
                    send({ ...data, token: version });
                    if (samples && !location.hash && document.activeElement === document.body &&
                        matchMedia("(min-width: 851px) and (pointer: fine)").matches) {
                        requestAnimationFrame(() => {
                            if (document.activeElement === document.body && !location.hash)
                                document.getElementById("target")?.focus({ preventScroll: true });
                        });
                    }
                    return;
                }
                if (data?.token !== version || data.kind !== pending.kind)
                    return unavailable("Unexpected conversion response. Reset to try again.");
                clearTimeout(timer);
                const { raw, ...reply } = data;
                if (data.kind === "convert" && data.ok) {
                    if (!(raw instanceof Uint8Array) || data.bytes !== raw.length)
                        return unavailable("Invalid output bytes. Reset to try again.");
                    result = { bytes: raw, format: pending.options.to };
                    try { reply.rendered = previewRows(data.rendered); }
                    catch { return unavailable("Invalid preview. Reset to try again."); }
                }
                pending = undefined;
                send(reply);
            };
        }
        if (request.kind !== "start") worker.postMessage(request);
    } catch { unavailable("Web workers are unavailable. Reset to try again."); }
}

async function readFile({ file, guide, token, kind }) {
    try {
        if (!(file instanceof File)) throw Error("Select a local file.");
        if (guide && file.size > 16384) throw Error("The demo accepts up to 16 KiB. Try the full converter.");
        if (file.size > 8 * 1024 * 1024) throw Error("Input must be no larger than 8 MiB.");
        const input = decoder.decode(await file.arrayBuffer());
        if (version === token) send({ token, kind, ok: true, input });
    } catch (error) {
        send({ token, kind, ok: false, error: error instanceof TypeError ? "Select a UTF-8 table." : error.message });
    }
}

async function save({ kind, token, command }) {
    if (version !== token || !result) return;
    try {
        if (kind === "copy") {
            await navigator.clipboard.writeText(command ?? decoder.decode(result.bytes));
            send({ token, kind, ok: true, label: command ? "Command copied" : "Copied!" });
        } else {
            const extensions = { csv: "csv", tsv: "tsv", markdown: "md", ascii: "txt", ansi: "ansi", ir: "ir", ndjson: "jsonl", html: "html" };
            const url = URL.createObjectURL(new Blob([result.bytes], { type: "application/octet-stream" }));
            const link = document.createElement("a");
            link.href = url;
            link.download = "table." + extensions[result.format];
            link.click();
            setTimeout(() => URL.revokeObjectURL(url), 1000);
            send({ token, kind, ok: true });
        }
    } catch {
        send({ token, kind, ok: false, error: kind === "copy"
            ? "Clipboard access was blocked. Use Download in the full converter to save the original output."
            : "Download failed. Check your browser settings." });
    }
}

function dispatch(request) {
    if (request.kind === "copy" || request.kind === "download") return save(request);
    if (request.token < version) return;
    version = request.token;
    result = undefined;
    if (pending || request.kind === "start") cancel();
    if (request.kind === "invalidate") return;
    if (request.kind === "file") return readFile(request);
    run(request);
}
ports.toEngine.subscribe(dispatch);
window.addEventListener("pagehide", event => {
    if (!event.persisted) {
        ports.toEngine.unsubscribe(dispatch);
        cancel();
    } else if (pending) {
        cancel();
        send({ token: version, kind: "ready", ok: false, error: "Conversion interrupted. Reset to try again." });
    } else cancel();
});
