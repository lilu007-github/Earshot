//! Real recognition of the Mac version's test audio (English and Chinese conversations at 16 kHz), when the
//! bundled model has been downloaded (`earshot-cli fetch-models`); skipped with a note otherwise.

use std::path::PathBuf;

use earshot_core::asr::Recognizer;
use earshot_core::chunker::Chunker;
use earshot_core::endpoint::EndpointConfig;
use earshot_core::segment::Segment;
use earshot_core::transcript::Transcript;
use earshot_engine::models::{models_dir, STREAMING_MODEL};
use earshot_engine::streaming::StreamingRecognizer;
use earshot_engine::wav::read_mono_16k;

fn fixture(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../mac/Tests/EarshotTests/Fixtures").join(name)
}

/// Every final segment of the file, fed in 100 ms chunks like live audio.
fn transcribe(name: &str) -> Option<Vec<Segment>> {
    let model = models_dir().join(STREAMING_MODEL);
    if !model.is_dir() {
        eprintln!("skipped: no model at {} (run earshot-cli fetch-models)", model.display());
        return None;
    }
    let mut recognizer = StreamingRecognizer::new(&model, EndpointConfig::default()).expect("recognizer");
    let mut transcript = Transcript::new();
    let mut chunker = Chunker::default();
    for chunk in chunker.push(&read_mono_16k(&fixture(name)).expect("fixture")) {
        for segment in recognizer.feed(&chunk).expect("feed") {
            transcript.apply(segment);
        }
    }
    for segment in recognizer.flush().expect("flush") {
        transcript.apply(segment);
    }
    Some(transcript.segments().iter().filter(|s| s.is_final()).cloned().collect())
}

fn joined(segments: &[Segment]) -> String {
    segments.iter().map(|s| s.text.to_lowercase()).collect::<Vec<_>>().join(" ")
}

#[test]
fn english_conversation_is_recognized_in_sentences() {
    let Some(finals) = transcribe("conversation.wav") else { return };
    let text = joined(&finals);
    for phrase in ["small talk", "winter", "seasons"] {
        assert!(text.contains(phrase), "missing {phrase:?} in: {text}");
    }
    assert!(
        finals.len() >= 3,
        "endpoints should split a 25 s conversation into sentences, got {}: {text}",
        finals.len()
    );
    assert!(finals.iter().all(|s| s.end_ms > s.start_ms));
    assert!(finals.windows(2).all(|w| w[0].end_ms <= w[1].start_ms + 1), "sentences in order");
}

#[test]
fn chinese_conversation_is_recognized() {
    let Some(finals) = transcribe("conversation-zh.wav") else { return };
    let text = joined(&finals);
    for phrase in ["方便", "会议", "星期"] {
        assert!(text.contains(phrase), "missing {phrase:?} in: {text}");
    }
    assert!(finals.len() >= 2, "got {}: {text}", finals.len());
}
