//! The WASM worker and native C callers share the same conversion path.
#![deny(unsafe_code, unsafe_op_in_unsafe_fn)]

#[allow(unsafe_code)]
mod conversion;

#[cfg(target_arch = "wasm32")]
#[allow(unsafe_code)]
mod worker;

#[cfg(not(target_arch = "wasm32"))]
#[allow(unsafe_code)]
mod native;
