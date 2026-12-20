use table::{ansi_output, convert, detect, ndjson};

#[repr(C)]
pub(crate) struct Column {
    pub(crate) index: u32,
    pub(crate) width: u32,
    pub(crate) alignment: u32,
    pub(crate) overflow: u32,
}
#[repr(C)]
struct Options {
    terminal: u32,
    flags: u32,
    decimal: u32,
    alignment: u32,
    overflow: u32,
    overrides: *const Column,
    count: usize,
}
#[repr(C)]
struct Slice {
    data: *const u8,
    len: usize,
}
#[repr(C)]
struct Row {
    cells: *const Slice,
    len: usize,
}
#[repr(C)]
struct Buffer {
    data: *mut u8,
    len: usize,
}
extern "C" {
    fn table_web_render(
        options: *const Options,
        rows: *const Row,
        count: usize,
        ascii: u32,
        header: u32,
        output: *mut Buffer,
    ) -> u32;
    fn table_web_render_free(output: *mut Buffer);
}
fn format(id: u32) -> Result<&'static str, String> {
    match id {
        1 => Ok("csv"),
        2 => Ok("tsv"),
        3 => Ok("markdown"),
        4 => Ok("ascii"),
        5 => Ok("ansi"),
        6 => Ok("ir"),
        7 => Ok("ndjson"),
        8 => Ok("html"),
        _ => Err("unknown table format".into()),
    }
}
fn source_id(name: &str) -> u32 {
    (1..=8)
        .find(|id| format(*id).as_deref() == Ok(name))
        .unwrap_or(0)
}

pub(crate) struct Request<'a> {
    pub source: u32,
    pub destination: u32,
    pub flags: u32,
    pub terminal: u32,
    pub decimal: u32,
    pub alignment: u32,
    pub overflow: u32,
    pub columns: &'a [Column],
    pub glyphs: Option<&'a str>,
}

pub(crate) struct Output {
    pub bytes: Vec<u8>,
    pub source: u32,
    pub rows: u32,
    pub columns: u32,
    pub warnings: u32,
}

// @big_o {"function":"conversion::run","id":"abi_rows","n":"input bytes","m":"output bytes","work":"adapter bytes and cell descriptors, excluding parser and renderer","model":"O(n+m)"}
pub(crate) fn run(input: &[u8], request: Request, inspect: bool) -> Result<Output, String> {
    let Request {
        source,
        destination,
        flags,
        terminal,
        decimal,
        alignment,
        overflow,
        columns,
        glyphs,
    } = request;
    if flags & !255 != 0 || columns.len() > 10000 {
        return Err("invalid flags or too many column overrides".into());
    }
    if !inspect && flags & 48 == 48 {
        return Err("--keys and --arrays cannot be used together".into());
    }
    if !inspect && destination != 7 && flags & 112 != 0 {
        return Err("--keys, --arrays and --coerce-empty-to-null require NDJSON output".into());
    }
    let source = if source == 0 {
        detect::detect(input, glyphs)?
    } else {
        format(source)?
    };
    let (table, mixed) = convert::parse(source, input, flags & 1 != 0, glyphs)?;
    let t = &table.text;
    let nrows = t.rows.len() as u32;
    let ncols = t.header.iter().chain(&t.rows).next().map_or(0, Vec::len) as u32;
    if inspect {
        return Ok(Output {
            bytes: vec![],
            source: source_id(source),
            rows: nrows,
            columns: ncols,
            warnings: 0,
        });
    }
    if matches!(source, "ascii" | "ansi") && flags & 2 == 0 {
        return Err(
            "visual input is lossy; accept padding removal and possible prior clipping to continue"
                .into(),
        );
    }
    let destination = format(destination)?;
    let has_colors = table.has_colors();
    let paint = has_colors && destination == "ansi" && flags & (128 | 4) == 0;
    let mut preserved = matches!(destination, "html" | "ir");
    let output = match destination {
        "ascii" | "ansi" => {
            let fields: Vec<Slice> = t
                .header
                .iter()
                .chain(&t.rows)
                .flat_map(|r| {
                    r.iter().map(|s| Slice {
                        data: s.as_ptr(),
                        len: s.len(),
                    })
                })
                .collect();
            let rows: Vec<Row> = (0..t.rows.len() + usize::from(t.header.is_some()))
                .map(|i| Row {
                    cells: fields.as_ptr().wrapping_add(i * ncols as usize),
                    len: ncols as usize,
                })
                .collect();
            let options = Options {
                terminal,
                flags: if paint { flags & !8 } else { flags },
                decimal,
                alignment,
                overflow,
                overrides: columns.as_ptr(),
                count: columns.len(),
            };
            let mut buffer = Buffer {
                data: std::ptr::null_mut(),
                len: 0,
            };
            // SAFETY: The shared renderer borrows rows/options synchronously. Its buffer
            // is copied before release by that renderer's matching allocator.
            let status = unsafe {
                table_web_render(
                    &options,
                    rows.as_ptr(),
                    rows.len(),
                    u32::from(destination == "ascii"),
                    u32::from(t.header.is_some()),
                    &mut buffer,
                )
            };
            if status != 0 {
                return Err("invalid display options or insufficient table width".into());
            }
            let result = if buffer.len == 0 {
                vec![]
            } else {
                // SAFETY: A successful nonempty render points to len initialized bytes.
                unsafe { std::slice::from_raw_parts(buffer.data, buffer.len) }.to_vec()
            };
            // SAFETY: Return the live allocation to the matching renderer once.
            unsafe { table_web_render_free(&mut buffer) };
            if paint {
                match ansi_output::paint(&table, &result) {
                    Ok(painted) => {
                        preserved = true;
                        painted
                    }
                    Err(_) => result,
                }
            } else {
                result
            }
        }
        _ => {
            let mode = if flags & 16 != 0 {
                ndjson::OutputMode::Keys
            } else if flags & 32 != 0 {
                ndjson::OutputMode::Arrays
            } else {
                ndjson::OutputMode::Auto
            };
            convert::write(destination, &table, mode, flags & 64 != 0)?
        }
    };
    let warnings = u32::from(has_colors && !preserved) | (u32::from(mixed) << 1);
    Ok(Output {
        bytes: output,
        source: source_id(source),
        rows: nrows,
        columns: ncols,
        warnings,
    })
}
