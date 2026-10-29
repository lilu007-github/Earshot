//! A segment is one sentence as the recognizer sees it: first a `Partial` that is rewritten as more audio
//! arrives, then a `Final` that never changes. Both carry the same id, so a display can replace the partial in
//! place instead of showing the sentence twice.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum SegmentState {
    /// Still being recognized; replaced by the next update with the same id.
    Partial,
    /// The recognizer has ended the sentence; frozen.
    Final,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Segment {
    pub id: u64,
    /// Milliseconds from the start of the session.
    pub start_ms: u64,
    pub end_ms: u64,
    pub text: String,
    pub translation: Option<String>,
    pub state: SegmentState,
}

impl Segment {
    pub fn is_final(&self) -> bool {
        self.state == SegmentState::Final
    }
}

/// Hands out segment ids: one per sentence, kept across its partial updates, advanced when it ends.
#[derive(Debug, Default)]
pub struct SegmentBuilder {
    next_id: u64,
}

impl SegmentBuilder {
    pub fn new() -> Self {
        Self::default()
    }

    /// The sentence in progress, with the latest text.
    pub fn partial(&self, text: impl Into<String>, start_ms: u64, end_ms: u64) -> Segment {
        self.make(text, start_ms, end_ms, SegmentState::Partial)
    }

    /// Ends the sentence in progress; the next `partial` starts a new one.
    pub fn finish(&mut self, text: impl Into<String>, start_ms: u64, end_ms: u64) -> Segment {
        let segment = self.make(text, start_ms, end_ms, SegmentState::Final);
        self.next_id += 1;
        segment
    }

    /// Skips the sentence in progress without producing anything (an endpoint with no words).
    pub fn discard(&mut self) {
        self.next_id += 1;
    }

    fn make(&self, text: impl Into<String>, start_ms: u64, end_ms: u64, state: SegmentState) -> Segment {
        Segment {
            id: self.next_id,
            start_ms,
            end_ms: end_ms.max(start_ms),
            text: text.into(),
            translation: None,
            state,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_sentence_keeps_its_id_from_partial_to_final() {
        let mut builder = SegmentBuilder::new();
        let partial = builder.partial("今天下午", 0, 500);
        let final_ = builder.finish("今天下午三点开会", 0, 1_800);
        assert_eq!(partial.id, final_.id);
        assert_eq!(partial.state, SegmentState::Partial);
        assert!(final_.is_final());
    }

    #[test]
    fn the_next_sentence_gets_the_next_id() {
        let mut builder = SegmentBuilder::new();
        let first = builder.finish("one", 0, 900);
        let second = builder.partial("two", 900, 1_000);
        assert_eq!(second.id, first.id + 1);
        builder.discard();
        assert_eq!(builder.partial("four", 2_000, 2_100).id, first.id + 2);
    }

    #[test]
    fn the_end_never_precedes_the_start() {
        let builder = SegmentBuilder::new();
        assert_eq!(builder.partial("x", 500, 400).end_ms, 500);
    }

    #[test]
    fn segments_serialize_for_the_window() {
        let segment = SegmentBuilder::new().partial("hi", 1, 2);
        let json = serde_json::to_string(&segment).unwrap();
        assert!(json.contains("\"startMs\":1"), "{json}");
        assert!(json.contains("\"state\":\"partial\""), "{json}");
    }
}
