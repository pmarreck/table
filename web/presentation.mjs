// Only the presentation changes. Original UTF-8 bytes remain independently owned.
const decoder = new TextDecoder("utf-8", { fatal: true });
export function visibleOutput(bytes, format, printer) {
    const text = decoder.decode(bytes);
    if (format === "ir") {
        return text.replace(/[\x00-\x1f\x7f]/g, control => {
            const code = control.charCodeAt(0);
            return printer.encodeMap.get(code) + (code === 30 ? "\n" : "");
        });
    }
    // Escape controls cannot style the page or disguise the copied raw output.
    return text.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/g, control => printer.encodeMap.get(control.charCodeAt(0)));
}
export function irLegend(printer) {
    return [[28,"FS"], [29,"GS"], [30,"RS"], [31,"US"], [27,"ESC"]]
        .map(([code, name]) => `${printer.encodeMap.get(code)} ${name}`).join("    ");
}

// Use only the engine's canonical HTML. Read text and a pair of hex colors
// from an inert document. Never insert its nodes or attributes into the page.
export function previewRows(html) {
    if (!html) return [];
    // Keep inline CSS inert even under a strict style-src policy.
    const annotated = html.replace(/<(table|tr|th|td) style="/g, '<$1 data-colors="');
    const table = new DOMParser().parseFromString(annotated, "text/html").querySelector("table");
    if (!table) return [];
    const channel = (cell, name) => {
        for (const element of [cell, cell.parentElement, table]) {
            for (const declaration of (element.dataset.colors ?? "").split(";")) {
                const [key, value] = declaration.split(":");
                if (key === name && /^#[a-f0-9]{6}$/i.test(value)) return value;
            }
        }
        return "";
    };
    return Array.from(table.rows).slice(0, 40).map(row => Array.from(row.cells, cell => ({
        header: cell.localName === "th", text: cell.textContent,
        foreground: channel(cell, "color"), background: channel(cell, "background-color"),
    })));
}

export function borderHint(input, options) {
    const visual = ["ascii", "ansi"].includes(options.from);
    if (!visual && (options.from !== "auto" || !/^\s*(?:[┌╭╔─┏│┬]|\+[-═]|[-=]{3,}\+)/.test(input))) return "";
    const expected = options.glyphs || (options.from === "ascii" ? "+ - |" : "+ - |  or  ┌ ┬ ┐ ├ ┼ ┤ └ ┴ ┘ ─ │");
    return "Check the box borders. Expected " + expected + ". Configure the list in the CLI with --visual-glyphs.";
}
