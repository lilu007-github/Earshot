//! The engines behind Earshot for Windows: speech recognition with sherpa-onnx now; translation with
//! CTranslate2 and audio capture with flexaudio to follow. Each implements a trait from `earshot-core`.

pub mod capture;
pub mod download;
pub mod models;
pub mod offline;
pub mod streaming;
pub mod translation;
pub mod wav;
