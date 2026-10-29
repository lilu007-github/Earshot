//! Real translation with the converted Opus-MT models, when they are present (`scripts/convert-mt-models.py`).

use earshot_core::translate::Translator;
use earshot_engine::models::models_dir;
use earshot_engine::translation::{OpusTranslator, Pair};

fn load(pair: Pair) -> Option<OpusTranslator> {
    if !models_dir().join(pair.dir_name()).join("model.bin").is_file() {
        eprintln!("skipped: no {} under {}", pair.dir_name(), models_dir().display());
        return None;
    }
    Some(OpusTranslator::load(&models_dir(), pair).expect("translator"))
}

#[test]
fn english_to_chinese() {
    let Some(mut translator) = load(Pair::EnZh) else { return };
    let out = translator.translate("Good morning. The meeting is on Wednesday afternoon.").unwrap();
    assert!(out.contains("早") || out.contains("上午"), "{out}");
    assert!(out.contains("会") && out.contains("三"), "{out}");
    assert_eq!(translator.translate("   ").unwrap(), "");
}

#[test]
fn chinese_to_english() {
    let Some(mut translator) = load(Pair::ZhEn) else { return };
    let out = translator.translate("我们下周的会议改到星期三下午三点。").unwrap().to_lowercase();
    assert!(out.contains("meeting") && out.contains("wednesday"), "{out}");
}
