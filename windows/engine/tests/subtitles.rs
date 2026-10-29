//! Subtitle files from the Mac version's video fixture: the MP4's sound is decoded, recognized with both
//! stages, translated into Chinese and written as .zh.srt and .en-zh.srt. Skipped when models are missing.

use std::path::PathBuf;

use earshot_engine::download::{sense_voice_model_ready, streaming_model_ready};
use earshot_engine::models::models_dir;
use earshot_engine::subtitles;

#[test]
fn an_english_video_gets_chinese_and_bilingual_files() {
    let translation = models_dir().join("opus-mt-en-zh-ct2").join("model.bin").is_file();
    if !streaming_model_ready() || !sense_voice_model_ready() || !translation {
        eprintln!("skipped: models missing under {}", models_dir().display());
        return;
    }
    let video = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../mac/Tests/EarshotTests/Fixtures/conversation-video.mp4");
    let out = std::env::temp_dir().join(format!("earshot-subtitles-{}", std::process::id()));
    std::fs::create_dir_all(&out).unwrap();
    let mut last = 0.0;
    let written = subtitles::make(&video, "zh", Some(&out), &mut |f| last = f).expect("subtitle files");
    assert_eq!(last, 1.0);
    assert_eq!(written.source_language, "en");
    assert_eq!(written.names.translated, out.join("conversation-video.zh.srt"));
    assert_eq!(written.names.bilingual, Some(out.join("conversation-video.en-zh.srt")));
    let chinese = std::fs::read_to_string(&written.names.translated).unwrap();
    let bilingual = std::fs::read_to_string(written.names.bilingual.as_ref().unwrap()).unwrap();
    assert!(
        chinese.contains("-->") && chinese.chars().any(|c| ('\u{4e00}'..='\u{9fff}').contains(&c)),
        "{chinese}"
    );
    assert!(bilingual.to_lowercase().contains("small talk"), "{bilingual}");
    std::fs::remove_dir_all(&out).unwrap();
}
