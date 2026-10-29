//! Fixing up recognizer output: the bilingual Zipformer model writes English in capitals ("HELLO HOW ARE
//! YOU"), which looks like shouting in a subtitle.

/// Lowercases text that is shouted in capitals, capitalizing sentence starts and "I". Text that is mostly
/// lowercase already, or mostly not Latin (Chinese), is left alone.
pub fn restore_case(text: &str) -> String {
    if !is_shouted(text) {
        return text.to_owned();
    }
    let mut out = String::with_capacity(text.len());
    let mut sentence_start = true;
    let mut word = String::new();
    let flush = |word: &mut String, out: &mut String, sentence_start: &mut bool| {
        if word.is_empty() {
            return;
        }
        let lower = word.to_lowercase();
        if *sentence_start || lower == "i" || lower.starts_with("i'") {
            let mut chars = lower.chars();
            if let Some(first) = chars.next() {
                out.extend(first.to_uppercase());
                out.push_str(chars.as_str());
            }
        } else {
            out.push_str(&lower);
        }
        *sentence_start = false;
        word.clear();
    };
    for ch in text.chars() {
        if ch.is_alphabetic() || ch == '\'' {
            word.push(ch);
            continue;
        }
        flush(&mut word, &mut out, &mut sentence_start);
        out.push(ch);
        if matches!(ch, '.' | '!' | '?' | '。' | '！' | '？') {
            sentence_start = true;
        }
    }
    flush(&mut word, &mut out, &mut sentence_start);
    out
}

/// Whether `text` is mostly Chinese (CJK ideographs), deciding the translation direction.
pub fn is_mostly_chinese(text: &str) -> bool {
    script(text) == Script::Chinese
}

/// The writing system most of a text's letters belong to.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Script {
    Latin,
    Chinese,
    /// Any kana makes it Japanese: Japanese sentences mix kana with Chinese characters.
    Japanese,
    Korean,
    Other,
}

pub fn script(text: &str) -> Script {
    let letters: Vec<char> = text.chars().filter(|c| c.is_alphabetic()).collect();
    if letters.is_empty() {
        return Script::Other;
    }
    if letters.iter().any(|c| is_kana(*c)) {
        return Script::Japanese;
    }
    let (mut cjk, mut hangul, mut latin) = (0, 0, 0);
    for c in &letters {
        if is_cjk(*c) {
            cjk += 1;
        } else if is_hangul(*c) {
            hangul += 1;
        } else if c.is_ascii_alphabetic() {
            latin += 1;
        }
    }
    let half = letters.len().div_ceil(2);
    if hangul >= half {
        Script::Korean
    } else if cjk >= half {
        Script::Chinese
    } else if latin >= half {
        Script::Latin
    } else {
        Script::Other
    }
}

fn is_cjk(c: char) -> bool {
    matches!(c as u32, 0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xF900..=0xFAFF | 0x20000..=0x2FA1F)
}

fn is_kana(c: char) -> bool {
    matches!(c as u32, 0x3040..=0x30FF | 0x31F0..=0x31FF | 0xFF66..=0xFF9F)
}

fn is_hangul(c: char) -> bool {
    matches!(c as u32, 0x1100..=0x11FF | 0x3130..=0x318F | 0xAC00..=0xD7AF)
}

/// At least four Latin letters, nine in ten of them capitals.
fn is_shouted(text: &str) -> bool {
    let latin: Vec<char> = text.chars().filter(|c| c.is_ascii_alphabetic()).collect();
    if latin.len() < 4 {
        return false;
    }
    let upper = latin.iter().filter(|c| c.is_ascii_uppercase()).count();
    upper * 10 >= latin.len() * 9
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shouting_becomes_sentences() {
        assert_eq!(restore_case("HELLO HOW ARE YOU. I'M FINE THANKS"), "Hello how are you. I'm fine thanks");
        assert_eq!(restore_case("WHAT'S UP? NOT MUCH"), "What's up? Not much");
        assert_eq!(restore_case("YES I DO"), "Yes I do");
    }

    #[test]
    fn ordinary_text_is_left_alone() {
        assert_eq!(restore_case("Hello there"), "Hello there");
        assert_eq!(restore_case("NASA and the EU met"), "NASA and the EU met");
        assert_eq!(restore_case("OK"), "OK");
        assert_eq!(restore_case("今天下午三点开会"), "今天下午三点开会");
    }

    #[test]
    fn chinese_is_told_from_english() {
        assert!(is_mostly_chinese("今天下午三点开会"));
        assert!(is_mostly_chinese("我们用 zoom 开会"));
        assert!(!is_mostly_chinese("Let's meet at 3 pm"));
        assert!(!is_mostly_chinese("123"));
    }

    #[test]
    fn scripts_are_told_apart() {
        assert_eq!(script("Let's meet at 3 pm"), Script::Latin);
        assert_eq!(script("今天下午三点开会"), Script::Chinese);
        assert_eq!(script("水曜日の午後3時なら空いています"), Script::Japanese);
        assert_eq!(script("다음 주 회의 시간을 바꾸고 싶어요"), Script::Korean);
        assert_eq!(
            script("你好，今日得唔得闲倾下偈"),
            Script::Chinese,
            "Cantonese is written in Chinese characters"
        );
        assert_eq!(script("123 ..."), Script::Other);
    }

    #[test]
    fn mixed_chinese_and_shouted_english() {
        assert_eq!(restore_case("我们用 ZOOM 开会 OK"), "我们用 zoom 开会 ok");
    }
}
