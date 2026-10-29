//! Streaming recognition with sherpa-onnx's online transducer (Zipformer): audio in 100 ms chunks, a partial
//! rewritten after each, a final when the recognizer's endpoint rules say the sentence ended.

use std::path::Path;

use earshot_core::asr::{AsrError, Recognizer};
use earshot_core::endpoint::EndpointConfig;
use earshot_core::segment::{Segment, SegmentBuilder};
use earshot_core::text::restore_case;
use earshot_core::SAMPLE_RATE;
use sherpa_onnx::{OnlineRecognizer, OnlineRecognizerConfig, OnlineStream};

use crate::models::StreamingModelFiles;

pub struct StreamingRecognizer {
    recognizer: OnlineRecognizer,
    stream: OnlineStream,
    builder: SegmentBuilder,
    samples_fed: u64,
    sentence_start_ms: u64,
    /// The last partial text sent, to stay quiet while nothing changes.
    last_partial: String,
}

impl StreamingRecognizer {
    /// Loads the model in `dir` (see `StreamingModelFiles::discover`) with `endpoint` deciding sentence ends.
    pub fn new(dir: &Path, endpoint: EndpointConfig) -> Result<Self, AsrError> {
        let files = StreamingModelFiles::discover(dir)?;
        let path = |p: &Path| Some(p.to_string_lossy().into_owned());
        let mut config = OnlineRecognizerConfig::default();
        config.model_config.transducer.encoder = path(&files.encoder);
        config.model_config.transducer.decoder = path(&files.decoder);
        config.model_config.transducer.joiner = path(&files.joiner);
        config.model_config.tokens = path(&files.tokens);
        config.model_config.num_threads = 2;
        config.decoding_method = Some("greedy_search".into());
        let (rule1, rule2, rule3) = endpoint.sanitized().recognizer_rules();
        config.enable_endpoint = true;
        config.rule1_min_trailing_silence = rule1;
        config.rule2_min_trailing_silence = rule2;
        config.rule3_min_utterance_length = rule3;
        let recognizer = OnlineRecognizer::create(&config)
            .ok_or_else(|| AsrError::Create(format!("sherpa-onnx refused the model in {}", dir.display())))?;
        let stream = recognizer.create_stream();
        Ok(Self {
            recognizer,
            stream,
            builder: SegmentBuilder::new(),
            samples_fed: 0,
            sentence_start_ms: 0,
            last_partial: String::new(),
        })
    }

    fn now_ms(&self) -> u64 {
        self.samples_fed * 1_000 / SAMPLE_RATE as u64
    }

    /// Decodes everything the stream has, turning endpoints into finals and the rest into a partial.
    fn drain(&mut self, out: &mut Vec<Segment>, finishing: bool) {
        while self.recognizer.is_ready(&self.stream) {
            self.recognizer.decode(&self.stream);
            if self.recognizer.is_endpoint(&self.stream) {
                self.end_sentence(out);
                self.recognizer.reset(&self.stream);
            }
        }
        let text = self.current_text();
        if finishing {
            self.end_sentence(out);
        } else if !text.is_empty() && text != self.last_partial {
            out.push(self.builder.partial(text.clone(), self.sentence_start_ms, self.now_ms()));
            self.last_partial = text;
        }
    }

    fn end_sentence(&mut self, out: &mut Vec<Segment>) {
        let text = self.current_text();
        if text.is_empty() {
            self.builder.discard();
        } else {
            out.push(self.builder.finish(text, self.sentence_start_ms, self.now_ms()));
        }
        self.sentence_start_ms = self.now_ms();
        self.last_partial.clear();
    }

    fn current_text(&self) -> String {
        self.recognizer
            .get_result(&self.stream)
            .map(|result| restore_case(result.text.trim()))
            .unwrap_or_default()
    }
}

impl Recognizer for StreamingRecognizer {
    fn feed(&mut self, samples: &[f32]) -> Result<Vec<Segment>, AsrError> {
        self.stream.accept_waveform(SAMPLE_RATE as i32, samples);
        self.samples_fed += samples.len() as u64;
        let mut out = Vec::new();
        self.drain(&mut out, false);
        Ok(out)
    }

    fn flush(&mut self) -> Result<Vec<Segment>, AsrError> {
        self.stream.input_finished();
        let mut out = Vec::new();
        self.drain(&mut out, true);
        Ok(out)
    }
}
