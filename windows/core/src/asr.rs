//! What a speech recognizer looks like to the rest of the app. The engine crate implements it with
//! sherpa-onnx; tests use a scripted one.

use crate::segment::Segment;

#[derive(Debug, thiserror::Error)]
pub enum AsrError {
    #[error("model files missing: {0}")]
    MissingModel(String),
    #[error("the recognizer could not be created: {0}")]
    Create(String),
    #[error("recognition failed: {0}")]
    Recognize(String),
}

/// Fed 16 kHz mono samples on one thread; returns what changed since the last call: a rewritten partial, a
/// final, or both (the final of one sentence and the partial start of the next).
pub trait Recognizer: Send {
    fn feed(&mut self, samples: &[f32]) -> Result<Vec<Segment>, AsrError>;
    /// The end of the audio: whatever is still partial becomes final.
    fn flush(&mut self) -> Result<Vec<Segment>, AsrError>;
}
