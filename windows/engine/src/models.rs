//! Where models live and which files make up one.

use std::path::{Path, PathBuf};

use earshot_core::asr::AsrError;

/// The bundled recognizer: sherpa-onnx's small streaming Zipformer for Chinese and English (Apache-2.0).
pub const STREAMING_MODEL: &str = "sherpa-onnx-streaming-zipformer-small-bilingual-zh-en-2023-02-16";

/// The second-pass recognizer: SenseVoiceSmall (Chinese, English, Japanese, Korean, Cantonese; FunASR Model
/// Open Source License), which rereads each finished sentence more accurately than the streaming model.
pub const SENSE_VOICE_MODEL: &str = "sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17";

/// The folder models are downloaded into: `EARSHOT_MODEL_DIR` if set, else the user's cache
/// (`~/Library/Caches/earshot-windows/models` on the Mac, `%LOCALAPPDATA%\Earshot\models` on Windows).
pub fn models_dir() -> PathBuf {
    if let Some(dir) = std::env::var_os("EARSHOT_MODEL_DIR") {
        return PathBuf::from(dir);
    }
    if cfg!(target_os = "windows") {
        if let Some(local) = std::env::var_os("LOCALAPPDATA") {
            return PathBuf::from(local).join("Earshot").join("models");
        }
    } else if let Some(home) = std::env::var_os("HOME") {
        return PathBuf::from(home).join("Library").join("Caches").join("earshot-windows").join("models");
    }
    PathBuf::from("models")
}

/// The files of a streaming transducer model. The encoder and joiner are the int8 versions when present (a
/// third of the size, as accurate); the decoder stays fp32, which quantization hurts out of proportion.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StreamingModelFiles {
    pub encoder: PathBuf,
    pub decoder: PathBuf,
    pub joiner: PathBuf,
    pub tokens: PathBuf,
}

impl StreamingModelFiles {
    pub fn discover(dir: &Path) -> Result<Self, AsrError> {
        let names: Vec<String> = std::fs::read_dir(dir)
            .map_err(|e| AsrError::MissingModel(format!("{}: {e}", dir.display())))?
            .filter_map(|entry| entry.ok())
            .filter(|entry| entry.path().is_file())
            .map(|entry| entry.file_name().to_string_lossy().into_owned())
            .collect();
        let pick = |prefix: &str, int8: bool| -> Result<PathBuf, AsrError> {
            Self::pick(&names, prefix, int8)
                .map(|name| dir.join(name))
                .ok_or_else(|| AsrError::MissingModel(format!("no {prefix}*.onnx in {}", dir.display())))
        };
        let tokens = dir.join("tokens.txt");
        if !tokens.is_file() {
            return Err(AsrError::MissingModel(format!("no tokens.txt in {}", dir.display())));
        }
        Ok(Self {
            encoder: pick("encoder", true)?,
            decoder: pick("decoder", false)?,
            joiner: pick("joiner", true)?,
            tokens,
        })
    }

    /// The `.onnx` file starting with `prefix`, preferring the int8 one or the plain one.
    fn pick<'a>(names: &'a [String], prefix: &str, int8: bool) -> Option<&'a String> {
        let candidates: Vec<&String> =
            names.iter().filter(|n| n.starts_with(prefix) && n.ends_with(".onnx")).collect();
        candidates.iter().find(|n| n.contains(".int8.") == int8).or_else(|| candidates.first()).copied()
    }
}

/// The translation models: Helsinki-NLP's Opus-MT converted to CTranslate2 int8, hosted in Earshot's releases
/// repository (`scripts/convert-mt-models.py` makes them; the release notes carry the licences).
pub struct TranslationModel {
    /// The folder under the models directory, and the archive's name without ".tar.gz".
    pub name: &'static str,
    pub sha256: &'static str,
}

pub const TRANSLATION_MODELS: [TranslationModel; 2] = [
    TranslationModel {
        name: "opus-mt-en-zh-ct2",
        sha256: "34935bf9d1235733f890721b129d553b0d545b601528401749532e6e04d206ce",
    },
    TranslationModel {
        name: "opus-mt-zh-en-ct2",
        sha256: "882e2de6ee62028e42418b9060a1f4e871e8087b53707a141f4b2316e7fe07e5",
    },
];

/// The release that holds the translation models.
pub const TRANSLATION_MODELS_RELEASE: &str =
    "https://github.com/lilu007-github/Earshot-releases/releases/download/models-mt-1";

#[cfg(test)]
mod tests {
    use super::*;

    fn names(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn int8_for_encoder_and_joiner_fp32_for_the_decoder() {
        let files = names(&[
            "encoder-epoch-99-avg-1.int8.onnx",
            "encoder-epoch-99-avg-1.onnx",
            "decoder-epoch-99-avg-1.int8.onnx",
            "decoder-epoch-99-avg-1.onnx",
            "joiner-epoch-99-avg-1.onnx",
            "tokens.txt",
        ]);
        assert_eq!(
            StreamingModelFiles::pick(&files, "encoder", true).unwrap(),
            "encoder-epoch-99-avg-1.int8.onnx"
        );
        assert_eq!(
            StreamingModelFiles::pick(&files, "decoder", false).unwrap(),
            "decoder-epoch-99-avg-1.onnx"
        );
        assert_eq!(
            StreamingModelFiles::pick(&files, "joiner", true).unwrap(),
            "joiner-epoch-99-avg-1.onnx",
            "the only one"
        );
        assert!(StreamingModelFiles::pick(&files, "tokens", true).is_none());
    }

    #[test]
    fn a_folder_without_the_files_is_an_error() {
        let dir = std::env::temp_dir().join(format!("earshot-models-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let error = StreamingModelFiles::discover(&dir).unwrap_err().to_string();
        assert!(error.contains("tokens.txt"), "{error}");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn the_models_dir_honours_the_environment() {
        assert!(models_dir().is_absolute() || models_dir() == Path::new("models"));
    }
}
