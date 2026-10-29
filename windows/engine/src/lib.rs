//! The engines behind Earshot for Windows: speech recognition with sherpa-onnx now; translation with
//! CTranslate2 and audio capture with flexaudio to follow. Each implements a trait from `earshot-core`.

pub mod capture;
pub mod download;
pub mod media;
pub mod models;
pub mod offline;
pub mod streaming;
pub mod subtitles;
pub mod translation;
pub mod wav;
