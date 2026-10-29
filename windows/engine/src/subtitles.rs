//! Subtitle files for a video or audio file: decode its sound, recognize with both stages, translate what
//! isn't in the target language, write the files beside it.

use std::path::{Path, PathBuf};

use earshot_core::asr::Recognizer;
use earshot_core::chunker::Chunker;
use earshot_core::endpoint::EndpointConfig;
use earshot_core::subtitle_files::{self, SubtitleNames};
use earshot_core::text::{script, Script};
use earshot_core::transcript::Transcript;
use earshot_core::translate::Translator;

use crate::download::sense_voice_model_ready;
use crate::media::decode_to_16k_mono;
use crate::models::{models_dir, SENSE_VOICE_MODEL, STREAMING_MODEL};
use crate::offline::TwoStageRecognizer;
use crate::streaming::StreamingRecognizer;
use crate::translation::{OpusTranslator, Pair};

#[derive(Debug, thiserror::Error)]
pub enum SubtitleError {
    #[error("{0}")]
    Media(#[from] crate::media::MediaError),
    #[error("{0}")]
    Recognizer(#[from] earshot_core::asr::AsrError),
    #[error("{0}")]
    Translator(#[from] earshot_core::translate::TranslateError),
    #[error("nothing was heard in the file")]
    Silent,
    #[error("couldn't write {0}: {1}")]
    Write(String, String),
}

/// What was written, and what the video turned out to be in.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Written {
    pub names: SubtitleNames,
    pub source_language: String,
}

/// The language code of a transcript, by the script most of its text is in.
pub fn source_language(transcript: &Transcript) -> &'static str {
    let text: String = transcript.segments().iter().map(|s| s.text.as_str()).collect::<Vec<_>>().join(" ");
    match script(&text) {
        Script::Chinese => "zh",
        Script::Japanese => "ja",
        Script::Korean => "ko",
        Script::Latin | Script::Other => "en",
    }
}

/// Decodes and recognizes `media` with the installed recognizers.
pub fn transcribe_file(media: &Path, progress: &mut dyn FnMut(f32)) -> Result<Transcript, SubtitleError> {
    let samples = decode_to_16k_mono(media)?;
    let streaming = models_dir().join(STREAMING_MODEL);
    let mut recognizer: Box<dyn Recognizer> = if sense_voice_model_ready() {
        Box::new(TwoStageRecognizer::new(
            &streaming,
            &models_dir().join(SENSE_VOICE_MODEL),
            EndpointConfig::default(),
        )?)
    } else {
        Box::new(StreamingRecognizer::new(&streaming, EndpointConfig::default())?)
    };
    let mut transcript = Transcript::new();
    let mut chunker = Chunker::default();
    let chunks = chunker.push(&samples);
    let total = chunks.len().max(1);
    for (i, chunk) in chunks.iter().enumerate() {
        for segment in recognizer.feed(chunk)? {
            transcript.apply(segment);
        }
        if i % 50 == 0 {
            progress(i as f32 / total as f32);
        }
    }
    let rest = chunker.flush();
    if !rest.is_empty() {
        for segment in recognizer.feed(&rest)? {
            transcript.apply(segment);
        }
    }
    for segment in recognizer.flush()? {
        transcript.apply(segment);
    }
    progress(1.0);
    Ok(transcript)
}

/// Translates every final that isn't already in `target` ("zh" or "en"); sentences the bundled models can't
/// translate (Japanese, Korean) are left as they are.
pub fn translate_into(transcript: &mut Transcript, target: &str) -> Result<(), SubtitleError> {
    let wanted = if target == "en" { Pair::ZhEn } else { Pair::EnZh };
    let mut translator: Option<OpusTranslator> = None;
    let finals: Vec<(u64, String)> =
        transcript.segments().iter().filter(|s| s.is_final()).map(|s| (s.id, s.text.clone())).collect();
    for (id, text) in finals {
        if Pair::for_text(&text) != Some(wanted) {
            continue;
        }
        if translator.is_none() {
            translator = Some(OpusTranslator::load(&models_dir(), wanted)?);
        }
        let translation = translator.as_mut().expect("loaded").translate(&text)?;
        if !translation.is_empty() {
            transcript.set_translation(id, &text, translation);
        }
    }
    Ok(())
}

/// Makes the subtitle files for `media` in `target`, beside it or in `folder`.
pub fn make(
    media: &Path,
    target: &str,
    folder: Option<&Path>,
    progress: &mut dyn FnMut(f32),
) -> Result<Written, SubtitleError> {
    let mut transcript = transcribe_file(media, progress)?;
    if transcript.segments().iter().all(|s| !s.is_final()) {
        return Err(SubtitleError::Silent);
    }
    let source = source_language(&transcript);
    let same = source == target;
    if !same {
        translate_into(&mut transcript, target)?;
    }
    let names = subtitle_files::names(media, source, target, folder);
    let (translated, bilingual) = subtitle_files::contents(&transcript, same);
    write(&names.translated, &translated)?;
    if let (Some(path), Some(text)) = (&names.bilingual, bilingual) {
        write(path, &text)?;
    }
    Ok(Written { names, source_language: source.to_owned() })
}

fn write(path: &PathBuf, text: &str) -> Result<(), SubtitleError> {
    std::fs::write(path, text).map_err(|e| SubtitleError::Write(path.display().to_string(), e.to_string()))
}
