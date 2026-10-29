//! The second pass on the Mac version's test audio: SenseVoice rereads what the streaming model cut, so all
//! five languages come out as proper sentences. Skipped when either model is missing.

use std::path::PathBuf;

use earshot_core::asr::Recognizer;
use earshot_core::chunker::Chunker;
use earshot_core::endpoint::EndpointConfig;
use earshot_core::transcript::Transcript;
use earshot_engine::download::{sense_voice_model_ready, streaming_model_ready};
use earshot_engine::models::{models_dir, SENSE_VOICE_MODEL, STREAMING_MODEL};
use earshot_engine::offline::TwoStageRecognizer;
use earshot_engine::wav::read_mono_16k;

fn fixture(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../mac/Tests/EarshotTests/Fixtures").join(name)
}

fn transcribe(name: &str) -> Option<String> {
    if !streaming_model_ready() || !sense_voice_model_ready() {
        eprintln!("skipped: models missing under {}", models_dir().display());
        return None;
    }
    let mut recognizer = TwoStageRecognizer::new(
        &models_dir().join(STREAMING_MODEL),
        &models_dir().join(SENSE_VOICE_MODEL),
        EndpointConfig::default(),
    )
    .expect("recognizer");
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
    Some(
        transcript
            .segments()
            .iter()
            .filter(|s| s.is_final())
            .map(|s| s.text.clone())
            .collect::<Vec<_>>()
            .join(" "),
    )
}

#[test]
fn english_comes_out_as_sentences() {
    let Some(text) = transcribe("conversation.wav") else { return };
    // Short phrases: a sentence cut by the 8 s rule can land inside a word, and the reread then loses it.
    for phrase in ["what's up", "small talk", "winter", "seasons do"] {
        assert!(text.to_lowercase().contains(phrase), "missing {phrase:?} in: {text}");
    }
    assert!(text.contains('.') || text.contains('?'), "SenseVoice punctuates: {text}");
}

#[test]
fn chinese_japanese_korean_and_cantonese_are_read() {
    for (name, phrases) in [
        ("conversation-zh.wav", vec!["方便说话", "下周的会议", "星期"]),
        ("conversation-ja.wav", vec!["もしもし", "会議", "水曜日"]),
        ("conversation-ko.wav", vec!["여보세요", "회의"]),
        ("conversation-yue.wav", vec!["开会", "星期三"]),
    ] {
        let Some(text) = transcribe(name) else { return };
        for phrase in phrases {
            assert!(text.contains(phrase), "{name}: missing {phrase:?} in: {text}");
        }
    }
}
