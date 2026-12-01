use std::io::{self, IsTerminal, Read, Write};
use table::convert;

const FORMATS: &[&str] = &["csv", "tsv", "markdown", "ir", "ascii", "ansi", "ndjson", "html"];

fn run() -> Result<(), String> {
    let mut args = std::env::args().skip(1);
    let mut from = None;
    let mut to = None;
    let mut header = true;
    let mut header_explicit = false;
    let mut visual_options = Vec::new();
    let mut preserve_color = None;
    let mut allow_lossy = false;
    let mut glyphs = None;
    let (mut json_keys, mut json_arrays, mut empty_null, mut json_warning) = (false, false, false, false);
    while let Some(arg) = args.next() {
        let (key, inline) = match arg.split_once('=') { Some((key, value)) => (key, Some(value.to_owned())), None => (arg.as_str(), None) };
        match key {
            "--jsonl" | "--ndjson" | "--json" if inline.is_none() => { to = Some("ndjson".into()); json_warning |= key == "--json"; }
            "--keys" if inline.is_none() => json_keys = true,
            "--arrays" if inline.is_none() => json_arrays = true,
            "--coerce-empty-to-null" if inline.is_none() => empty_null = true,
            "--visual-glyphs" => {
                glyphs = Some(match inline { Some(v) => v, None => args.next().ok_or("--visual-glyphs requires a value")? });
            }
            "--allow-lossy" if inline.is_none() => allow_lossy = true,
            "--from" | "--to" => {
                let value = match inline { Some(v) => v, None => args.next().ok_or_else(|| format!("{key} requires a value"))? };
                if key == "--from" { from = Some(value); } else { to = Some(value); }
            }
            "--widths" | "--align" | "--overflow" | "--terminal-width" | "--color" | "--decimal-separator" => {
                let mut value = match inline { Some(v) => v, None => args.next().ok_or_else(|| format!("{key} requires a value"))? };
                if key == "--color" {
                    preserve_color = Some(value == "always" || (value == "auto" && color_allowed()));
                    if value == "auto" { value = if auto_color() { "always" } else { "never" }.into(); }
                }
                visual_options.push(key.to_owned()); visual_options.push(value);
            }
            "--plain" if inline.is_none() => visual_options.push(key.to_owned()),
            "--header" if inline.is_none() => { header = true; header_explicit = true; }
            "--no-header" if inline.is_none() => { header = false; header_explicit = true; }
            "--about" if inline.is_none() => { println!("table {} — Convert tabular data; PF={}{} {}", env!("CARGO_PKG_VERSION"), platform(), variant(), env!("TABLE_BUILD_LABEL")); return Ok(()); }
            "-h" | "--help" if inline.is_none() => { println!("Usage: table [--from auto|csv|tsv|markdown|ir|ascii|ansi|ndjson|jsonl|html] --to csv|tsv|markdown|ir|ascii|ansi|ndjson|jsonl|html [--header|--no-header]\nInput format is detected when --from is omitted. Ambiguous input requires --from.\nAutodetection buffers stdin; explicit --from tsv retains fixed-width visual streaming.\nVisual output: --widths, --align, --overflow, --terminal-width, --color, --plain, --decimal-separator.\nNDJSON output: --ndjson or --jsonl, [--keys|--arrays], [--coerce-empty-to-null].\nNDJSON arrays use --header (default) or --no-header on input; --arrays includes available headers.\nASCII and ANSI input require --allow-lossy. Use --visual-glyphs for custom borders.\nHTML input reads one rectangular table and supports inline colors.\nIR input accepts T1 and T2. IR output uses T1 without metadata and T2 with metadata.\nHTML, IR and colored ANSI can preserve color. Color loss is reported on stderr."); return Ok(()); }
            _ => return Err(format!("unknown option: {arg}")),
        }
    }
    if json_warning { eprintln!("table: --json emits NDJSON/JSONL, not a single JSON document; use --jsonl or --ndjson"); }
    let to = normalize(to.ok_or("--to is required")?);
    if !FORMATS.contains(&to.as_str()) { return Err("output formats: csv, tsv, markdown, ir, ascii, ansi, ndjson, jsonl, html".into()); }
    if json_keys && json_arrays { return Err("--keys and --arrays cannot be used together".into()); }
    if to != "ndjson" && (json_keys || json_arrays || empty_null) { return Err("--keys, --arrays and --coerce-empty-to-null require NDJSON output".into()); }
    let json_mode = if json_keys { table::ndjson::OutputMode::Keys } else if json_arrays { table::ndjson::OutputMode::Arrays } else { table::ndjson::OutputMode::Auto };
    let autodetect = from.as_deref().is_none_or(|value| value == "auto");
    let mut input = Vec::new();
    let from = if autodetect {
        io::stdin().read_to_end(&mut input).map_err(|e| e.to_string())?;
        table::detect::detect(&input, glyphs.as_deref())?.to_owned()
    } else { normalize(from.unwrap()) };
    if !FORMATS.contains(&from.as_str()) { return Err("input formats: auto, csv, tsv, markdown, ir, ascii, ansi, ndjson, jsonl, html".into()); }
    if header_explicit && from != "csv" && from != "tsv" && from != "ndjson" { return Err("--header and --no-header apply only to CSV, TSV or NDJSON array input".into()); }
    let visual = to == "ascii" || to == "ansi";
    let visual_input = from == "ascii" || from == "ansi";
    if visual_input && !allow_lossy { return Err("visual input is lossy; pass --allow-lossy to accept padding removal and possible prior clipping".into()); }
    if !visual_input && (allow_lossy || glyphs.is_some()) { return Err("--allow-lossy and --visual-glyphs require visual input".into()); }
    if !visual && !visual_options.is_empty() { return Err("display options require ASCII or ANSI output".into()); }
    if visual && preserve_color.is_none() {
        let color = auto_color();
        visual_options.extend(["--color".into(), if color { "always" } else { "never" }.into()]);
    }
    if visual && from != "tsv" && !visual_options.iter().any(|arg| arg == "--terminal-width") {
        let columns = std::env::var("COLUMNS").ok().and_then(|s| s.trim_start().parse::<usize>().ok()).filter(|n| *n > 0 && *n <= 10000);
        if let Some(width) = columns.or_else(|| terminal_width().map(usize::from)) {
            visual_options.extend(["--terminal-width".into(), width.to_string()]);
        }
    }
    if from == "tsv" && visual && !autodetect {
        eprintln!("table: visual output may clip, pad, or sanitize cell contents");
        return table::visual::render_tsv(to == "ascii", header, &visual_options);
    }
    if !autodetect { io::stdin().read_to_end(&mut input).map_err(|e| e.to_string())?; }
    let (table, mixed_colors) = convert::parse(&from, &input, header, glyphs.as_deref())?;
    let has_colors = table.has_colors();
    let plain = visual_options.iter().any(|option| option == "--plain");
    let paint = has_colors && to == "ansi" && !plain && preserve_color.unwrap_or_else(color_allowed);
    let (output, preserved) = if visual {
        eprintln!("table: visual output may clip, pad, or sanitize cell contents");
        if paint {
            visual_options.extend(["--color".into(), "never".into()]);
        }
        let rendered = table::visual::render(&table.text, to == "ascii", &visual_options)?;
        if paint {
            match table::ansi_output::paint(&table, &rendered) {
                Ok(painted) => (painted, true),
                Err(_) => (rendered, false),
            }
        } else {
            (rendered, false)
        }
    } else {
        (convert::write(&to, &table, json_mode, empty_null)?, matches!(to.as_str(), "html" | "ir"))
    };
    if has_colors && !preserved {
        eprintln!("table: {}", convert::DISCARDED_COLOR);
    }
    if mixed_colors {
        eprintln!("table: {}", convert::MIXED_ANSI);
    }
    io::stdout().write_all(&output).map_err(|e| e.to_string())
}
fn main() { if let Err(e) = run() { eprintln!("table: {e}"); std::process::exit(1); } }
fn normalize(format: String) -> String { if format == "jsonl" { "ndjson".into() } else { format } }

fn platform() -> &'static str {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("linux", "x86_64") => "linux-amd64",
        ("linux", "aarch64") => "linux-arm64",
        ("macos", "aarch64") => "macos-arm64",
        ("windows", "x86_64") => "mswin-amd64",
        ("windows", "aarch64") => "mswin-arm64",
        _ => "unsupported",
    }
}
fn variant() -> &'static str {
    if cfg!(all(target_os = "linux", target_env = "gnu")) { " VARIANT=gnu" }
    else if cfg!(all(target_os = "linux", target_env = "musl")) { " VARIANT=musl" }
    else { "" }
}

fn auto_color() -> bool {
    io::stdout().is_terminal() && color_allowed()
}

fn color_allowed() -> bool {
    std::env::var_os("NO_COLOR").is_none() && std::env::var("TERM").ok().as_deref() != Some("dumb")
}

#[cfg(unix)]
fn terminal_width() -> Option<u16> {
    use std::os::fd::AsRawFd;
    let stdout = io::stdout();
    if !stdout.is_terminal() { return None; }
    let mut size = libc::winsize { ws_row: 0, ws_col: 0, ws_xpixel: 0, ws_ypixel: 0 };
    // stdout is open, and size points to writable storage for TIOCGWINSZ.
    let result = unsafe { libc::ioctl(stdout.as_raw_fd(), libc::TIOCGWINSZ, &mut size) };
    if result == 0 && size.ws_col != 0 { Some(size.ws_col) } else { None }
}

#[cfg(not(unix))]
fn terminal_width() -> Option<u16> { None }
