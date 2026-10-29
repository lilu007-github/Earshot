//! The part of Earshot for Windows that knows nothing about Windows: how audio is cut into chunks, how a
//! recognizer's words become segments, when a sentence ends, what a transcript is and how it is exported, and
//! how translation requests queue up. Everything here is plain Rust with tests, so it runs on the Mac that
//! develops it as well as on Windows. The recognizer, the capture and the window live in other crates.

pub mod asr;
pub mod chunker;
pub mod endpoint;
pub mod segment;
pub mod subtitle_files;
pub mod text;
pub mod transcript;
pub mod translate;

/// Every engine takes 16 kHz mono f32 samples; capture resamples to this.
pub const SAMPLE_RATE: u32 = 16_000;
