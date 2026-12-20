import { createEngine } from "./engine.mjs";
import PrintableBinary from "./printable-binary.mjs";
import { visibleOutput, irLegend, borderHint } from "./presentation.mjs";

const reply = (kind, token, values = {}) => ({ kind, token, ok: false, source: "auto", rows: 0, columns: 0, display: "", error: "", warning: "", bytes: 0, ...values });
let engine;
let module;
let printer;
function message(error) {
    const text = String(error?.message ?? error);
    if (/ambiguous|specify --from|cannot detect|could not detect|unable to detect|unrecognized input/i.test(text)) {
        return "The input format is unclear. Choose an input format from the dropdown.";
    }
    return text;
}
async function resource(path) {
    const response = await fetch(new URL(path, import.meta.url));
    if (!response.ok) throw new Error("The conversion engine could not be loaded. Reload to try again.");
    return response;
}
const ready = (async () => {
    const [binary, map] = await Promise.all([resource("./table.wasm"), resource("./character_map.txt")]);
    printer = new PrintableBinary({ map: PrintableBinary.parseMap(await map.text()) });
    engine = await createEngine(await binary.arrayBuffer());
    module = engine.module;
    postMessage(reply("ready", 0, { ok: true, display: irLegend(printer) }));
})();
ready.catch(error => postMessage(reply("ready", 0, { error: message(error) })));
self.onmessage = async ({ data }) => {
    const { kind, token, input, options } = data;
    if (kind !== "inspect" && kind !== "convert" && kind !== "example") return;
    try {
        await ready;
        if (kind === "example") {
            const { generate } = await import("./examples.mjs");
            const example = await generate(engine, data);
            postMessage(reply(kind, token, { ok: true, example }));
            return;
        }
        if (data.limited && new TextEncoder().encode(input).length > 16384)
            throw Error("The demo accepts up to 16 KiB. Try the full converter.");
        const result = engine.convert(input, options, kind === "inspect");
        const values = { ok: result.ok, source: result.source, rows: result.rows, columns: result.columns, error: result.error ? message(result.error) : "" };
        if (!result.ok && (result.source === "auto" || kind === "inspect")) {
            const hint = borderHint(input, options);
            if (hint) values.error = hint + " " + values.error;
        }
        if (result.ok && kind === "convert") {
            values.display = visibleOutput(result.bytes, options.to, printer);
            values.legend = irLegend(printer);
            // Keep the raw conversion independent of the bounded previews.
            // Parse the emitted Markdown/ANSI, including any clipping or loss.
            const ir = options.to === "ir" ? result : engine.convert(input, { ...options, to: "ir" });
            if (ir.ok) {
                let end = Math.min(ir.bytes.length, 65536);
                while ((ir.bytes[end] & 0xc0) === 0x80) end--;
                values.native = visibleOutput(ir.bytes.subarray(0, end), "ir", printer) +
                    (end < ir.bytes.length ? "\n… Preview limited to 64 KiB" : "");
            }
            if (["markdown", "html", "ansi"].includes(options.to) && result.bytes.length <= 262144 &&
                result.columns <= 128 && result.rows * result.columns <= 5000 && !(options.to === "ansi" && options.plain)) {
                const html = options.to === "html" ? result :
                    engine.convert(result.bytes, { from: options.to, to: "html", allowLossy: true });
                if (html.ok) values.rendered = new TextDecoder().decode(html.bytes);
            }
            const warnings = [];
            if (["ascii", "ansi"].includes(result.source)) warnings.push("Boxed input loses padding and may already be clipped.");
            if (result.warnings & 1) warnings.push("Color data was discarded.");
            if (result.warnings & 2) warnings.push("Cells with mixed ANSI colors use their first visible color.");
            values.ansi = "";
            if (data.guide) {
                if (options.to === "ansi") {
                    const raw = new TextDecoder().decode(result.bytes);
                    values.display = raw.replace(/\x1b\[[\d;]*m/g, "");
                    values.ansi = raw.split("\n", 41).slice(0, 40).join("\n").replace(/\n$/, "");
                    warnings.push("Terminal tables may clip, pad or replace text.");
                }
                const lines = values.display.split("\n", 42);
                if (lines.length > 41) {
                    values.display = lines.slice(0, 40).join("\n") + "\n";
                    warnings.push("First 40 lines shown. Copy includes all rows.");
                }
            }
            values.warning = warnings.join(" ");
            values.bytes = result.bytes.length;
            values.raw = result.bytes;
        }
        const output = reply(kind, token, values);
        postMessage(output, output.raw ? [output.raw.buffer] : []);
    } catch (error) {
        postMessage(reply(kind, token, { error: message(error) }));
        // A trapped instance is discarded; the next explicit request gets fresh memory.
        if (error instanceof WebAssembly.RuntimeError && module) engine = await createEngine(module);
    }
};
