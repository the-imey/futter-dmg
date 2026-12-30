//! Shared, offline dictation core for FUtter.
//!
//! Native shells use the C ABI in `ffi` for model loading, streaming recognition,
//! download validation, and the model catalog.

pub mod asr;
pub mod catalog;
pub mod download;
mod ffi;

pub use ffi::*;

/// Version of the shared core ABI.
pub const CORE_ABI_VERSION: u32 = 1;

/// Version of the bundled tinyasr runtime expected by the catalog.
pub fn tinyasr_abi_version() -> u32 {
    tinyasr::version()
}
