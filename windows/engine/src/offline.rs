//! The second pass: once the streaming recognizer ends a sentence, SenseVoiceSmall reads that sentence's
//! audio again. It is more accurate than the small streaming model, knows Japanese, Korean and Cantonese as
//! well as Chinese and English, and writes punctuation and proper casing, but it needs the whole sentence,
//! so the live partial still comes from the streaming model. The same two-stage shape as the Mac app
//! (Apple's preview, then Parakeet or SenseVoice for the final).

use std::collections::VecDeque;
use std::path::Path;

use earshot_core::asr::{AsrError, Recognizer};
use earshot_core::endpoint::EndpointConfig;
use earshot_core::segment::Segment;
use earshot_core::SAMPLE_RATE;
use sherpa_onnx::{OfflineRecognizer, OfflineRecognizerConfig};

use crate::streaming::StreamingRecognizer;

/// SenseVoiceSmall through sherpa-onnx's offline recognizer: one call per finished sentence.
pub struct SenseVoiceRecognizer {
    recognizer: OfflineRecognizer,
}

impl SenseVoiceRecognizer {
    pub fn new(dir: &Path) -> Result<Self, AsrError> {
        let model = dir.join("model.int8.onnx");
        let tokens = dir.join("tokens.txt");
        if !model.is_file() || !tokens.is_file() {
            return Err(AsrError::MissingModel(format!(
                "no model.int8.onnx and tokens.txt in {}",
                dir.display()
            )));
        }
        let mut config = OfflineRecognizerConfig::default();
        config.model_config.sense_voice.model = Some(model.to_string_lossy().into_owned());
        config.model_config.sense_voice.language = Some("auto".into());
        config.model_config.sense_voice.use_itn = true;
        config.model_config.tokens = Some(tokens.to_string_lossy().into_owned());
        config.model_config.num_threads = 2;
        config.decoding_method = Some("greedy_search".into());
        let recognizer = OfflineRecognizer::create(&config).ok_or_else(|| {
            AsrError::Create(format!("sherpa-onnx refused the SenseVoice model in {}", dir.display()))
        })?;
        Ok(Self { recognizer })
    }

    /// The text of one sentence of 16 kHz mono audio; empty when nothing was heard.
    pub fn recognize(&self, samples: &[f32]) -> String {
        if samples.len() < SAMPLE_RATE as usize / 4 {
            return String::new();
        }
        let stream = self.recognizer.create_stream();
        stream.accept_waveform(SAMPLE_RATE as i32, samples);
        self.recognizer.decode(&stream);
        stream.get_result().map(|r| r.text.trim().to_owned()).unwrap_or_default()
    }
}

/// How much audio is kept for rereading: longer than any sentence the endpoint rules allow.
const KEEP_SECONDS: u64 = 60;

/// Streaming partials and endpoints from the Zipformer, finals reread by SenseVoice.
pub struct TwoStageRecognizer {
    streaming: StreamingRecognizer,
    second_pass: SenseVoiceRecognizer,
    /// Recent audio, with the session time of its first sample.
    audio: VecDeque<f32>,
    audio_start_ms: u64,
    fed: u64,
}

impl TwoStageRecognizer {
    pub fn new(
        streaming_dir: &Path,
        sense_voice_dir: &Path,
        endpoint: EndpointConfig,
    ) -> Result<Self, AsrError> {
        Ok(Self {
            streaming: StreamingRecognizer::new(streaming_dir, endpoint)?,
            second_pass: SenseVoiceRecognizer::new(sense_voice_dir)?,
            audio: VecDeque::new(),
            audio_start_ms: 0,
            fed: 0,
        })
    }

    fn keep(&mut self, samples: &[f32]) {
        self.audio.extend(samples);
        self.fed += samples.len() as u64;
        let limit = (KEEP_SECONDS * SAMPLE_RATE as u64) as usize;
        if self.audio.len() > limit {
            let drop = self.audio.len() - limit;
            self.audio.drain(..drop);
            self.audio_start_ms += drop as u64 * 1_000 / SAMPLE_RATE as u64;
        }
    }

    /// The kept audio between two session times.
    fn slice(&self, start_ms: u64, end_ms: u64) -> Vec<f32> {
        let to_index = |ms: u64| -> usize {
            ((ms.saturating_sub(self.audio_start_ms)) * SAMPLE_RATE as u64 / 1_000) as usize
        };
        let (from, to) = (to_index(start_ms).min(self.audio.len()), to_index(end_ms).min(self.audio.len()));
        self.audio.range(from..to).copied().collect()
    }

    /// Rereads each final with SenseVoice; the streaming text stays when SenseVoice hears nothing.
    fn reread(&self, updates: Vec<Segment>) -> Vec<Segment> {
        updates
            .into_iter()
            .map(|mut segment| {
                if segment.is_final() {
                    let text = self.second_pass.recognize(&self.slice(segment.start_ms, segment.end_ms));
                    if !text.is_empty() {
                        segment.text = text;
                    }
                }
                segment
            })
            .collect()
    }
}

impl Recognizer for TwoStageRecognizer {
    fn feed(&mut self, samples: &[f32]) -> Result<Vec<Segment>, AsrError> {
        self.keep(samples);
        let updates = self.streaming.feed(samples)?;
        Ok(self.reread(updates))
    }

    fn flush(&mut self) -> Result<Vec<Segment>, AsrError> {
        let updates = self.streaming.flush()?;
        Ok(self.reread(updates))
    }
}
