// libghostty handles terminal width, graphemes and SGR. Keep a separate plain
// transcript for assistive technology and browsers that cannot load the VT.
const cobalt = {
    scrollbackLimit: 0, fgColor: 0xffffff, bgColor: 0x132738,
    palette: [0x000000, 0xff0000, 0x38de21, 0xffe50a, 0x1460d2, 0xff005d, 0x00bbbb, 0xbbbbbb,
        0x555555, 0xf40e17, 0x3bd01d, 0xedc809, 0x5555ff, 0xff55ff, 0x6ae3fa, 0xffffff],
};

export async function loadTerminal() {
    const { Ghostty } = await import("./ghostty-web.js");
    return Ghostty.load();
}

// @big_o {"function":"terminal::paint","id":"readme_terminal","n":"input bytes","m":"viewport cells","work":"bytes and cells visited","model":"O(n+m)"}
export function paint(host, ghostty, ansi, lines, cols) {
    if (cols < 1 || cols > 2000) return;
    const vt = ghostty.createTerminal(cols, lines, cobalt);
    try {
        vt.write(ansi.replaceAll("\n", "\r\n"));
        vt.update();
        const cells = vt.getViewport();
        const grid = document.createDocumentFragment();
        for (let y = 0; y < lines; ++y) {
            const row = document.createElement("div");
            for (let x = 0; x < cols;) {
                const cell = cells[y * cols + x];
                if (!cell.codepoint) break;
                const span = document.createElement("span");
                const width = Math.max(1, cell.width);
                span.dataset.cell = x;
                span.style.width = width + "ch";
                span.style.color = `rgb(${cell.fg_r},${cell.fg_g},${cell.fg_b})`;
                span.style.backgroundColor = `rgb(${cell.bg_r},${cell.bg_g},${cell.bg_b})`;
                if (cell.flags & 1) span.style.fontWeight = "bold";
                span.textContent = cell.grapheme_len ? vt.getGraphemeString(y, x) : String.fromCodePoint(cell.codepoint);
                row.append(span);
                x += width;
            }
            grid.append(row);
        }
        host.replaceChildren(grid);
    } finally {
        vt.free();
    }
}

// Elm owns the transcript and the host. Only this element paints its cells.
// This is an output device. It has no input listeners, focus or cursor.
const terminal = loadTerminal().catch(() => null);
customElements.define("table-output", class extends HTMLElement {
    async setOutput(ansi) {
        this.replaceChildren();
        this.current = ansi;
        if (!ansi) return;
        const vt = await terminal;
        if (!vt || !this.isConnected || this.current !== ansi) return;
        const text = ansi.replace(/\x1b\[[\d;]*m/g, "");
        try {
            paint(this, vt, ansi, text.split("\n").length, text.indexOf("\n"));
            if (this.innerText !== text) this.replaceChildren();
        } catch { this.replaceChildren(); }
    }
    set ansi(value) { this.setOutput(value); }
});
