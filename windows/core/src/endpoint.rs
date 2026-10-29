//! When a sentence ends. Streaming recognizers decide this from silence: a pause after speech, or a sentence
//! that has gone on too long. The longest allowed sentence is also how late the translation can be, since a
//! sentence is translated only once it is final, so the live-subtitle profile keeps it short.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EndpointConfig {
    /// Silence after speech that ends the sentence.
    pub trailing_silence_ms: u32,
    /// A sentence this long is ended even without a pause.
    pub max_utterance_ms: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Profile {
    /// Live subtitles: cut at natural pauses, never let a sentence run long, so translations keep up. Half a
    /// second: at 0.7 s a conversation's pauses were never long enough and every cut came from the 8 s limit.
    Subtitles,
    /// Notes of a talk: longer sentences, fewer cuts mid-thought.
    Dictation,
}

impl EndpointConfig {
    pub const MIN_TRAILING_SILENCE_MS: u32 = 300;
    pub const MAX_TRAILING_SILENCE_MS: u32 = 3_000;
    pub const MIN_UTTERANCE_MS: u32 = 2_000;
    pub const MAX_UTTERANCE_MS: u32 = 60_000;
    /// Silence with no words yet that resets the recognizer, so a long quiet stretch doesn't become one sentence.
    pub const EMPTY_SILENCE_MS: u32 = 2_400;

    pub fn for_profile(profile: Profile) -> Self {
        match profile {
            Profile::Subtitles => Self { trailing_silence_ms: 500, max_utterance_ms: 8_000 },
            Profile::Dictation => Self { trailing_silence_ms: 1_200, max_utterance_ms: 20_000 },
        }
    }

    /// Clamped into the ranges that work, keeping the maximum sentence longer than the pause (otherwise the
    /// pause rule could never fire first).
    pub fn sanitized(self) -> Self {
        let trailing =
            self.trailing_silence_ms.clamp(Self::MIN_TRAILING_SILENCE_MS, Self::MAX_TRAILING_SILENCE_MS);
        let max = self.max_utterance_ms.clamp(Self::MIN_UTTERANCE_MS, Self::MAX_UTTERANCE_MS).max(trailing);
        Self { trailing_silence_ms: trailing, max_utterance_ms: max }
    }

    /// The three rules of a sherpa-onnx online recognizer, in seconds: (silence with no words, silence after
    /// words, longest sentence). Its Rust defaults are all zero, which turns endpointing off while looking on.
    pub fn recognizer_rules(&self) -> (f32, f32, f32) {
        (
            Self::EMPTY_SILENCE_MS as f32 / 1_000.0,
            self.trailing_silence_ms as f32 / 1_000.0,
            self.max_utterance_ms as f32 / 1_000.0,
        )
    }
}

impl Default for EndpointConfig {
    fn default() -> Self {
        Self::for_profile(Profile::Subtitles)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_default_is_the_subtitles_profile() {
        assert_eq!(EndpointConfig::default(), EndpointConfig::for_profile(Profile::Subtitles));
        assert!(
            EndpointConfig::default().max_utterance_ms <= 10_000,
            "a sentence bounds the translation delay"
        );
    }

    #[test]
    fn values_are_clamped_and_kept_consistent() {
        let wild = EndpointConfig { trailing_silence_ms: 10, max_utterance_ms: 1 }.sanitized();
        assert_eq!(wild.trailing_silence_ms, EndpointConfig::MIN_TRAILING_SILENCE_MS);
        assert_eq!(wild.max_utterance_ms, EndpointConfig::MIN_UTTERANCE_MS);
        let long = EndpointConfig { trailing_silence_ms: 9_000, max_utterance_ms: 1 }.sanitized();
        assert_eq!(long.trailing_silence_ms, EndpointConfig::MAX_TRAILING_SILENCE_MS);
        assert!(long.max_utterance_ms >= long.trailing_silence_ms);
        let fine = EndpointConfig::for_profile(Profile::Dictation);
        assert_eq!(fine.sanitized(), fine);
    }

    #[test]
    fn rules_are_in_seconds_and_never_zero() {
        let (empty, trailing, max) = EndpointConfig::default().recognizer_rules();
        assert!(empty > 0.0 && trailing > 0.0 && max > 0.0);
        assert_eq!(trailing, 0.5);
        assert_eq!(max, 8.0);
    }
}
