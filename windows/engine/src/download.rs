//! Fetching models on first run. k2-fsa's archives hold far more than the app loads (fp32 variants, test
//! audio), so each is streamed through bzip2 and tar and only the wanted files are written.

use std::io::Read;
use std::path::{Path, PathBuf};

use crate::models::{models_dir, SENSE_VOICE_MODEL, STREAMING_MODEL};

/// k2-fsa's release asset for a model folder name.
pub fn model_url(name: &str) -> String {
    format!("https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/{name}.tar.bz2")
}

/// The bundled streaming model's asset (Apache-2.0).
pub fn streaming_model_url() -> String {
    model_url(STREAMING_MODEL)
}

#[derive(Debug, thiserror::Error)]
pub enum DownloadError {
    #[error("download failed: {0}")]
    Network(String),
    #[error("the archive is damaged: {0}")]
    Archive(String),
    #[error("couldn't write the model: {0}")]
    Write(String),
}

/// Whether the streaming recognizer is installed.
pub fn streaming_model_ready() -> bool {
    models_dir().join(STREAMING_MODEL).join("tokens.txt").is_file()
}

/// Whether the second-pass recognizer is installed.
pub fn sense_voice_model_ready() -> bool {
    models_dir().join(SENSE_VOICE_MODEL).join("tokens.txt").is_file()
}

/// The files loaded from the streaming model: int8 encoder and joiner, fp32 decoder, tokens.
pub fn is_wanted(name: &str) -> bool {
    name == "tokens.txt"
        || (name.starts_with("encoder") && name.ends_with(".int8.onnx"))
        || (name.starts_with("joiner") && name.ends_with(".int8.onnx"))
        || (name.starts_with("decoder") && name.ends_with(".onnx") && !name.contains(".int8."))
}

/// The files loaded from the SenseVoice model: the int8 model and tokens.
pub fn is_wanted_sense_voice(name: &str) -> bool {
    name == "tokens.txt" || name == "model.int8.onnx"
}

/// Downloads and installs the streaming recognizer into the models folder, calling `progress` with bytes
/// received so far and the total if known. Nothing to do when it is already there.
pub fn fetch_streaming_model(progress: &mut dyn FnMut(u64, Option<u64>)) -> Result<PathBuf, DownloadError> {
    fetch(STREAMING_MODEL, is_wanted, 4, progress)
}

/// Downloads and installs the second-pass recognizer.
pub fn fetch_sense_voice_model(progress: &mut dyn FnMut(u64, Option<u64>)) -> Result<PathBuf, DownloadError> {
    fetch(SENSE_VOICE_MODEL, is_wanted_sense_voice, 2, progress)
}

fn fetch(
    name: &str,
    wanted: fn(&str) -> bool,
    expected: usize,
    progress: &mut dyn FnMut(u64, Option<u64>),
) -> Result<PathBuf, DownloadError> {
    let dir = models_dir().join(name);
    if dir.join("tokens.txt").is_file() {
        return Ok(dir);
    }
    let response = ureq::get(&model_url(name)).call().map_err(|e| DownloadError::Network(e.to_string()))?;
    let total = response
        .headers()
        .get("content-length")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.parse::<u64>().ok());
    let body = response.into_body().into_reader();
    let counted = Counting { inner: body, seen: 0, progress, total };
    install_wanted(counted, &dir, wanted, expected)?;
    Ok(dir)
}

/// Unpacks the streaming model's archive, keeping its four loaded files (see `install_wanted`).
pub fn install(archive: impl Read, dir: &Path) -> Result<(), DownloadError> {
    install_wanted(archive, dir, is_wanted, 4)
}

/// Unpacks `archive` (a .tar.bz2 whose entries sit under one top-level folder) into `dir`, keeping only the
/// `wanted` files, of which `expected` must turn up; written to a temporary folder first, so a broken
/// download leaves no half model.
pub fn install_wanted(
    archive: impl Read,
    dir: &Path,
    wanted: fn(&str) -> bool,
    expected: usize,
) -> Result<(), DownloadError> {
    let temporary = dir.with_extension("downloading");
    let _ = std::fs::remove_dir_all(&temporary);
    std::fs::create_dir_all(&temporary).map_err(|e| DownloadError::Write(e.to_string()))?;
    let mut tar = tar::Archive::new(bzip2::read::BzDecoder::new(archive));
    let mut kept = 0;
    for entry in tar.entries().map_err(|e| DownloadError::Archive(e.to_string()))? {
        let mut entry = entry.map_err(|e| DownloadError::Archive(e.to_string()))?;
        let path = entry.path().map_err(|e| DownloadError::Archive(e.to_string()))?.into_owned();
        let Some(name) = path.file_name().and_then(|n| n.to_str()).map(str::to_owned) else { continue };
        if path.components().count() != 2 || !wanted(&name) {
            continue;
        }
        entry.unpack(temporary.join(&name)).map_err(|e| DownloadError::Write(e.to_string()))?;
        kept += 1;
    }
    if kept < expected {
        let _ = std::fs::remove_dir_all(&temporary);
        return Err(DownloadError::Archive(format!("{kept} of {expected} model files found")));
    }
    let _ = std::fs::remove_dir_all(dir);
    std::fs::rename(&temporary, dir).map_err(|e| DownloadError::Write(e.to_string()))
}

struct Counting<'a, R: Read> {
    inner: R,
    seen: u64,
    progress: &'a mut dyn FnMut(u64, Option<u64>),
    total: Option<u64>,
}

impl<R: Read> Read for Counting<'_, R> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let n = self.inner.read(buf)?;
        self.seen += n as u64;
        (self.progress)(self.seen, self.total);
        Ok(n)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn only_the_loaded_files_are_wanted() {
        for name in [
            "tokens.txt",
            "encoder-epoch-99-avg-1.int8.onnx",
            "joiner-epoch-99-avg-1.int8.onnx",
            "decoder-epoch-99-avg-1.onnx",
        ] {
            assert!(is_wanted(name), "{name}");
        }
        for name in [
            "encoder-epoch-99-avg-1.onnx",
            "decoder-epoch-99-avg-1.int8.onnx",
            "bpe.model",
            "test_wavs/1.wav",
        ] {
            assert!(!is_wanted(name), "{name}");
        }
        assert!(is_wanted_sense_voice("model.int8.onnx") && is_wanted_sense_voice("tokens.txt"));
        assert!(!is_wanted_sense_voice("model.onnx"));
    }

    fn archive(files: &[(&str, &[u8])]) -> Vec<u8> {
        let mut tar = tar::Builder::new(Vec::new());
        for (path, data) in files {
            let mut header = tar::Header::new_gnu();
            header.set_size(data.len() as u64);
            header.set_mode(0o644);
            tar.append_data(&mut header, path, *data).unwrap();
        }
        let tar = tar.into_inner().unwrap();
        let mut encoder = bzip2::write::BzEncoder::new(Vec::new(), bzip2::Compression::fast());
        encoder.write_all(&tar).unwrap();
        encoder.finish().unwrap()
    }

    #[test]
    fn install_keeps_the_wanted_files_and_drops_the_rest() {
        let root = std::env::temp_dir().join(format!("earshot-download-{}", std::process::id()));
        let dir = root.join("model");
        let bytes = archive(&[
            ("m/tokens.txt", b"a b"),
            ("m/encoder-epoch-99-avg-1.int8.onnx", b"e"),
            ("m/encoder-epoch-99-avg-1.onnx", b"big"),
            ("m/joiner-epoch-99-avg-1.int8.onnx", b"j"),
            ("m/decoder-epoch-99-avg-1.onnx", b"d"),
            ("m/test_wavs/1.wav", b"w"),
        ]);
        install(bytes.as_slice(), &dir).unwrap();
        let mut names: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        assert_eq!(
            names,
            [
                "decoder-epoch-99-avg-1.onnx",
                "encoder-epoch-99-avg-1.int8.onnx",
                "joiner-epoch-99-avg-1.int8.onnx",
                "tokens.txt"
            ]
        );
        assert!(!dir.with_extension("downloading").exists());
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn the_sense_voice_archive_keeps_two_files() {
        let root = std::env::temp_dir().join(format!("earshot-download-sv-{}", std::process::id()));
        let dir = root.join("model");
        let bytes = archive(&[
            ("m/tokens.txt", b"a"),
            ("m/model.int8.onnx", b"i"),
            ("m/model.onnx", b"big"),
            ("m/test_wavs/1.wav", b"w"),
        ]);
        install_wanted(bytes.as_slice(), &dir, is_wanted_sense_voice, 2).unwrap();
        let mut names: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        assert_eq!(names, ["model.int8.onnx", "tokens.txt"]);
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn an_incomplete_archive_leaves_nothing_behind() {
        let root = std::env::temp_dir().join(format!("earshot-download-bad-{}", std::process::id()));
        let dir = root.join("model");
        let bytes = archive(&[("m/tokens.txt", b"a")]);
        let error = install(bytes.as_slice(), &dir).unwrap_err().to_string();
        assert!(error.contains("1 of 4"), "{error}");
        assert!(!dir.exists() && !dir.with_extension("downloading").exists());
        let _ = std::fs::remove_dir_all(&root);
    }
}
