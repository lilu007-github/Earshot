//! Subtitle files beside a video, named by language the way players expect: "Movie.zh.srt" holds the
//! translation, "Movie.en-zh.srt" the original over the translation. Only one file when the video is already
//! in the subtitle language.

use std::path::{Path, PathBuf};

use crate::transcript::{SubtitleText, Transcript};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubtitleNames {
    /// The subtitles in the target language alone.
    pub translated: PathBuf,
    /// Original and translation together; None when they are the same language.
    pub bilingual: Option<PathBuf>,
}

/// The file names for `video`, with `source` the language code the video is in ("en", "ja", "zh") and
/// `target` the subtitle language. `folder` overrides the video's folder (when it isn't writable).
pub fn names(video: &Path, source: &str, target: &str, folder: Option<&Path>) -> SubtitleNames {
    let folder = folder
        .map(Path::to_path_buf)
        .unwrap_or_else(|| video.parent().map(Path::to_path_buf).unwrap_or_default());
    let stem = video.file_stem().and_then(|s| s.to_str()).unwrap_or("subtitles");
    SubtitleNames {
        translated: folder.join(format!("{stem}.{target}.srt")),
        bilingual: (source != target).then(|| folder.join(format!("{stem}.{source}-{target}.srt"))),
    }
}

/// The two files' contents: when the video is already in the target language, the "translated" file holds the
/// original text, since there is nothing to translate.
pub fn contents(transcript: &Transcript, same_language: bool) -> (String, Option<String>) {
    if same_language {
        (transcript.to_srt(SubtitleText::Original), None)
    } else {
        (transcript.to_srt(SubtitleText::Translation), Some(transcript.to_srt(SubtitleText::Bilingual)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::segment::SegmentBuilder;

    #[test]
    fn files_are_named_by_language_beside_the_video() {
        let n = names(Path::new("/videos/Movie.mp4"), "en", "zh", None);
        assert_eq!(n.translated, PathBuf::from("/videos/Movie.zh.srt"));
        assert_eq!(n.bilingual, Some(PathBuf::from("/videos/Movie.en-zh.srt")));
        let same = names(Path::new("/videos/Movie.mp4"), "zh", "zh", Some(Path::new("/downloads")));
        assert_eq!(same.translated, PathBuf::from("/downloads/Movie.zh.srt"));
        assert_eq!(same.bilingual, None);
    }

    #[test]
    fn same_language_videos_get_the_original_only() {
        let mut transcript = Transcript::new();
        let mut builder = SegmentBuilder::new();
        transcript.apply(builder.finish("Hello.", 0, 1_000));
        transcript.set_translation(0, "Hello.", "你好。".into());
        let (translated, bilingual) = contents(&transcript, false);
        assert!(translated.contains("你好。") && !translated.contains("Hello."));
        assert!(bilingual.unwrap().contains("Hello.\n你好。"));
        let (original, none) = contents(&transcript, true);
        assert!(original.contains("Hello.") && none.is_none());
    }
}
