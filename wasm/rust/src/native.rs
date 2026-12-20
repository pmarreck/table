//! C ABI v1. No pointers into the worker's state and no process-wide allocator contract.
use crate::conversion::{self, Column, Output, Request};
use std::{ffi::c_int, mem::size_of, panic, ptr, slice, str};

#[repr(C)]
pub struct Settings {
    from: u32,
    to: u32,
    flags: u32,
    width: u32,
    decimal: u32,
    alignment: u32,
    overflow: u32,
    columns: *const Column,
    count: usize,
    glyphs: *const u8,
    glyph_len: usize,
}

#[repr(C)]
#[derive(Default)]
pub struct Converted {
    data: *const u8,
    len: usize,
    source: u32,
    rows: u32,
    columns: u32,
    warnings: u32,
}

impl Converted {
    fn own(bytes: Vec<u8>) -> Self {
        if bytes.is_empty() {
            return Self::default();
        }
        Self {
            len: bytes.len(),
            data: Box::into_raw(bytes.into_boxed_slice()).cast::<u8>(),
            ..Self::default()
        }
    }
}

// SAFETY: The caller must guarantee a single live, initialized, immutable range
// for the borrow. A zero count never requires a pointer, even for empty input.
unsafe fn borrow<'a, T>(data: *const T, len: usize) -> Result<&'a [T], String> {
    if len == 0 {
        return Ok(&[]);
    }
    if data.is_null() || !data.is_aligned() || len > isize::MAX as usize / size_of::<T>() {
        return Err("invalid pointer or length".into());
    }
    // SAFETY: The ranges are borrowed only for the synchronous conversion.
    Ok(unsafe { slice::from_raw_parts(data, len) })
}

// @big_o {"function":"native::convert","id":"native_borrow","n":"input bytes and options","work":"input validation including glyphs, excluding conversion","model":"O(n)"}
unsafe fn convert(
    options: *const Settings,
    input: *const u8,
    len: usize,
) -> Result<Output, String> {
    // SAFETY: The C contract requires a readable options record for the call.
    let opt = unsafe { &borrow(options, 1)?[0] };
    if opt.to == 0 || opt.to > 8 || opt.from > 8 {
        return Err("invalid source or destination format".into());
    }
    if opt.flags & 136 == 136 {
        return Err("color always and never are mutually exclusive".into());
    }
    if len > u32::MAX as usize || opt.count > 10000 || opt.glyph_len > 4096 {
        return Err("input, column count or glyph list exceeds library limits".into());
    }
    // SAFETY: table_convert_v1 borrows all three input ranges for this call only.
    let (input, columns, glyphs) = unsafe {
        (
            borrow(input, len)?,
            borrow(opt.columns, opt.count)?,
            borrow(opt.glyphs, opt.glyph_len)?,
        )
    };
    let glyphs = str::from_utf8(glyphs).map_err(|_| "invalid UTF-8 in border glyphs")?;
    let request = Request {
        source: opt.from,
        destination: opt.to,
        flags: opt.flags,
        terminal: opt.width,
        decimal: opt.decimal,
        alignment: opt.alignment,
        overflow: opt.overflow,
        columns,
        glyphs: (!glyphs.is_empty()).then_some(glyphs),
    };
    conversion::run(input, request, false)
}

/// # Safety
/// All nonempty input ranges must be readable for the call. The output must
/// point to a distinct writable record with no outstanding allocation.
#[no_mangle]
pub unsafe extern "C" fn table_convert_v1(
    options: *const Settings,
    input: *const u8,
    len: usize,
    output: *mut Converted,
) -> c_int {
    if output.is_null() || !output.is_aligned() {
        return 1;
    }
    // SAFETY: The caller supplies the read-only ranges described in table.h.
    let outcome = panic::catch_unwind(|| unsafe { convert(options, input, len) });
    let (status, result) = match outcome {
        Ok(Ok(value)) => (
            0,
            Converted {
                source: value.source,
                rows: value.rows,
                columns: value.columns,
                warnings: value.warnings,
                ..Converted::own(value.bytes)
            },
        ),
        Ok(Err(message)) => (1, Converted::own(message.into_bytes())),
        Err(_) => (1, Converted::own(b"internal conversion failure".to_vec())),
    };
    // SAFETY: The result is exclusively writable. It may be uninitialized.
    unsafe { output.write(result) };
    status
}

/// # Safety
/// Pass NULL, a cleared record, or the original unmodified result record.
#[no_mangle]
pub unsafe extern "C" fn table_free_v1(output: *mut Converted) {
    // SAFETY: Non-null results are live, exclusively writable records.
    if let Some(result) = unsafe { output.as_mut() } {
        let old = std::mem::take(result);
        if !old.data.is_null() {
            let bytes = ptr::slice_from_raw_parts_mut(old.data.cast_mut(), old.len);
            // SAFETY: Converted::own transferred exactly this boxed slice.
            unsafe { drop(Box::from_raw(bytes)) };
        }
    }
}
