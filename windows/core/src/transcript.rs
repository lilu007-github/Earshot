//! The transcript: segments in order, partials replaced in place, finals frozen, translations attached as they
//! arrive; and its exports.

use std::fmt::Write as _;

use crate::segment::{Segment, SegmentState};

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Transcript {
    segments: Vec<Segment>,
}

impl Transcript {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn segments(&self) -> &[Segment] {
        &self.segments
    }

    pub fn is_empty(&self) -> bool {
        self.segments.is_empty()
    }

    /// Takes a recognizer's update. A partial with a known id replaces the earlier partial; a final with that id
    /// replaces it and freezes; anything arriving for a frozen segment is ignored. Returns whether it changed.
    pub fn apply(&mut self, update: Segment) -> bool {
        match self.segments.iter_mut().find(|s| s.id == update.id) {
            Some(existing) if existing.state == SegmentState::Final => false,
            Some(existing) => {
                let translation = existing.translation.take();
                *existing = update;
                // A translation of the earlier text is kept until a newer one arrives: better than a blank.
                existing.translation = translation;
                true
            }
            None => {
                self.segments.push(update);
                true
            }
        }
    }

    /// Attaches a translation; `source` is the text it translated, so a translation of outdated partial text is
    /// dropped. Returns whether it was taken.
    pub fn set_translation(&mut self, id: u64, source: &str, translation: String) -> bool {
        match self.segments.iter_mut().find(|s| s.id == id) {
            Some(segment) if segment.text == source => {
                segment.translation = Some(translation);
                true
            }
            _ => false,
        }
    }

    /// The last few segments, newest last, for a subtitle window.
    pub fn tail(&self, count: usize) -> &[Segment] {
        let start = self.segments.len().saturating_sub(count);
        &self.segments[start..]
    }

    pub fn clear(&mut self) {
        self.segments.clear();
    }

    /// SRT of the final segments: original, translation, or original over translation.
    pub fn to_srt(&self, text: SubtitleText) -> String {
        let mut out = String::new();
        let mut index = 0;
        for segment in self.segments.iter().filter(|s| s.is_final()) {
            let Some(body) = text.body(segment) else { continue };
            index += 1;
            let _ = writeln!(
                out,
                "{index}\n{} --> {}\n{body}\n",
                srt_time(segment.start_ms),
                srt_time(segment.end_ms.max(segment.start_ms + 1))
            );
        }
        out
    }

    /// Markdown of the final segments, each with its time and the translation quoted under it.
    pub fn to_markdown(&self, title: &str) -> String {
        let mut out = format!("# {title}\n\n");
        for segment in self.segments.iter().filter(|s| s.is_final()) {
            let _ = writeln!(out, "**[{}]** {}", clock_time(segment.start_ms), segment.text);
            if let Some(translation) = &segment.translation {
                let _ = writeln!(out, "\n> {translation}");
            }
            out.push('\n');
        }
        out
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SubtitleText {
    Original,
    Translation,
    /// The original with the translation under it.
    Bilingual,
}

impl SubtitleText {
    fn body(self, segment: &Segment) -> Option<String> {
        match self {
            Self::Original => Some(segment.text.clone()),
            Self::Translation => segment.translation.clone(),
            Self::Bilingual => Some(match &segment.translation {
                Some(translation) => format!("{}\n{translation}", segment.text),
                None => segment.text.clone(),
            }),
        }
    }
}

/// "01:02:03,456"
pub fn srt_time(ms: u64) -> String {
    format!("{}:{:02},{:03}", hours_minutes(ms), ms / 1_000 % 60, ms % 1_000)
}

/// "mm:ss", with hours only past the first hour.
pub fn clock_time(ms: u64) -> String {
    let seconds = ms / 1_000;
    if seconds >= 3_600 {
        format!("{}:{:02}:{:02}", seconds / 3_600, seconds / 60 % 60, seconds % 60)
    } else {
        format!("{:02}:{:02}", seconds / 60, seconds % 60)
    }
}

fn hours_minutes(ms: u64) -> String {
    let seconds = ms / 1_000;
    format!("{:02}:{:02}", seconds / 3_600, seconds / 60 % 60)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::segment::SegmentBuilder;

    fn transcript() -> (Transcript, SegmentBuilder) {
        (Transcript::new(), SegmentBuilder::new())
    }

    #[test]
    fn a_partial_is_replaced_in_place_and_a_final_freezes_it() {
        let (mut transcript, mut builder) = transcript();
        assert!(transcript.apply(builder.partial("good", 0, 300)));
        assert!(transcript.apply(builder.partial("good morning", 0, 800)));
        assert_eq!(transcript.segments().len(), 1);
        assert_eq!(transcript.segments()[0].text, "good morning");
        let final_ = builder.finish("Good morning.", 0, 1_000);
        assert!(transcript.apply(final_.clone()));
        let mut stale = final_;
        stale.text = "late partial".into();
        stale.state = SegmentState::Partial;
        assert!(!transcript.apply(stale), "a frozen segment ignores updates");
        assert_eq!(transcript.segments()[0].text, "Good morning.");
    }

    #[test]
    fn translations_match_the_text_they_translated() {
        let (mut transcript, mut builder) = transcript();
        transcript.apply(builder.partial("good", 0, 300));
        assert!(!transcript.set_translation(0, "goodbye", "再见".into()), "translated text that is gone");
        assert!(transcript.set_translation(0, "good", "好".into()));
        transcript.apply(builder.partial("good morning", 0, 800));
        assert_eq!(
            transcript.segments()[0].translation.as_deref(),
            Some("好"),
            "kept until a newer one arrives"
        );
        assert!(transcript.set_translation(0, "good morning", "早上好".into()));
        transcript.apply(builder.finish("good morning", 0, 900));
        assert_eq!(transcript.segments()[0].translation.as_deref(), Some("早上好"));
    }

    #[test]
    fn the_tail_is_the_newest_segments() {
        let (mut transcript, mut builder) = transcript();
        for i in 0..5 {
            transcript.apply(builder.finish(format!("s{i}"), i * 1_000, i * 1_000 + 900));
        }
        let tail: Vec<_> = transcript.tail(2).iter().map(|s| s.text.as_str()).collect();
        assert_eq!(tail, ["s3", "s4"]);
        assert_eq!(transcript.tail(10).len(), 5);
    }

    #[test]
    fn srt_has_only_finals_and_the_asked_text() {
        let (mut transcript, mut builder) = transcript();
        transcript.apply(builder.finish("Hello.", 1_000, 2_500));
        transcript.set_translation(0, "Hello.", "你好。".into());
        transcript.apply(builder.finish("Untranslated.", 3_600_000, 3_601_000));
        transcript.apply(builder.partial("still", 4_000_000, 4_000_100));
        assert_eq!(
            transcript.to_srt(SubtitleText::Original),
            "1\n00:00:01,000 --> 00:00:02,500\nHello.\n\n2\n01:00:00,000 --> 01:00:01,000\nUntranslated.\n\n"
        );
        assert_eq!(
            transcript.to_srt(SubtitleText::Translation),
            "1\n00:00:01,000 --> 00:00:02,500\n你好。\n\n"
        );
        assert!(transcript
            .to_srt(SubtitleText::Bilingual)
            .starts_with("1\n00:00:01,000 --> 00:00:02,500\nHello.\n你好。\n\n2\n"));
    }

    #[test]
    fn markdown_quotes_the_translation() {
        let (mut transcript, mut builder) = transcript();
        transcript.apply(builder.finish("Hello.", 65_000, 66_000));
        transcript.set_translation(0, "Hello.", "你好。".into());
        assert_eq!(transcript.to_markdown("Talk"), "# Talk\n\n**[01:05]** Hello.\n\n> 你好。\n\n");
        assert_eq!(clock_time(3_661_000), "1:01:01");
    }
}
