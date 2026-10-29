//! `earshot-cli transcribe FILE.wav [--srt] [--pause-ms N] [--max-ms N]`: recognizes a 16 kHz WAV with the
//! bundled streaming model and prints the sentences with their times, or an SRT file. The two numbers override
//! the endpoint rules (silence that ends a sentence, longest sentence) for trying settings out.
//! `earshot-cli listen [--mic] [--seconds N]`: live recognition of what the computer plays (or the
//! microphone), partials rewritten on the line, finals kept; stops after N seconds (default 30).
//! `--translate` on either command translates each final into the other language (Chinese ↔ English) and
//! prints the translation under it.

use std::path::{Path, PathBuf};
use std::process::ExitCode;

use earshot_core::asr::Recognizer;
use earshot_core::chunker::Chunker;
use earshot_core::endpoint::EndpointConfig;
use earshot_core::transcript::{clock_time, SubtitleText, Transcript};
use earshot_core::translate::Translator;
use earshot_engine::capture::{Capture, Notice, Source};
use earshot_engine::download::{
    fetch_sense_voice_model, fetch_streaming_model, fetch_translation_models, sense_voice_model_ready,
};
use earshot_engine::models::SENSE_VOICE_MODEL;
use earshot_engine::models::{models_dir, STREAMING_MODEL};
use earshot_engine::offline::TwoStageRecognizer;
use earshot_engine::streaming::StreamingRecognizer;
use earshot_engine::subtitles;
use earshot_engine::translation::{OpusTranslator, Pair};
use earshot_engine::wav::read_mono_16k;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("transcribe") if args.len() >= 2 => {
            let srt = args.iter().any(|a| a == "--srt");
            let mut endpoint = EndpointConfig::default();
            if let Some(ms) = number_after(&args, "--pause-ms") {
                endpoint.trailing_silence_ms = ms;
            }
            if let Some(ms) = number_after(&args, "--max-ms") {
                endpoint.max_utterance_ms = ms;
            }
            let translate = args.iter().any(|a| a == "--translate");
            let streaming_only = args.iter().any(|a| a == "--streaming-only");
            match transcribe(&PathBuf::from(&args[1]), srt, endpoint, translate, streaming_only) {
                Ok(()) => ExitCode::SUCCESS,
                Err(error) => {
                    eprintln!("{error}");
                    ExitCode::FAILURE
                }
            }
        }
        Some("fetch-models") => {
            // Prints once per megabyte; `shown` is a Cell so every download can share the same reporter.
            let shown = std::cell::Cell::new(0u64);
            let mut progress = |received: u64, total: Option<u64>| {
                if received / (1 << 20) > shown.get() {
                    shown.set(received / (1 << 20));
                    eprint!(
                        "\r{} MB{}",
                        shown.get(),
                        total.map(|t| format!(" of {}", t >> 20)).unwrap_or_default()
                    );
                }
            };
            let result = fetch_streaming_model(&mut progress)
                .and_then(|first| {
                    eprintln!("\rstreaming recognizer at {}", first.display());
                    shown.set(0);
                    fetch_sense_voice_model(&mut progress)
                })
                .and_then(|second| {
                    eprintln!("\rsecond-pass recognizer at {}", second.display());
                    shown.set(0);
                    fetch_translation_models(&mut progress)
                });
            match result {
                Ok(()) => {
                    eprintln!("\rall models at {}", models_dir().display());
                    ExitCode::SUCCESS
                }
                Err(error) => {
                    eprintln!("{error}");
                    ExitCode::FAILURE
                }
            }
        }
        Some("subtitles") if args.len() >= 2 => {
            let target = args
                .iter()
                .position(|a| a == "--into")
                .and_then(|i| args.get(i + 1))
                .cloned()
                .unwrap_or("zh".into());
            match subtitles::make(Path::new(&args[1]), &target, None, &mut |fraction| {
                eprint!("\r{:3.0}%", fraction * 100.0);
            }) {
                Ok(written) => {
                    eprintln!(
                        "\rvideo in {}: {}",
                        written.source_language,
                        written.names.translated.display()
                    );
                    if let Some(bilingual) = written.names.bilingual {
                        eprintln!("and {}", bilingual.display());
                    }
                    ExitCode::SUCCESS
                }
                Err(error) => {
                    eprintln!("\r{error}");
                    ExitCode::FAILURE
                }
            }
        }
        Some("listen") => {
            let source =
                if args.iter().any(|a| a == "--mic") { Source::Microphone } else { Source::SystemAudio };
            let seconds = number_after(&args, "--seconds").unwrap_or(30);
            let translate = args.iter().any(|a| a == "--translate");
            match listen(source, seconds, translate) {
                Ok(()) => ExitCode::SUCCESS,
                Err(error) => {
                    eprintln!("{error}");
                    ExitCode::FAILURE
                }
            }
        }
        _ => {
            eprintln!(
                "usage: earshot-cli transcribe FILE.wav [--srt] [--pause-ms N] [--max-ms N] [--translate] [--streaming-only]"
            );
            eprintln!("       earshot-cli listen [--mic] [--seconds N] [--translate]");
            eprintln!("       earshot-cli subtitles VIDEO [--into zh|en]      # .zh.srt and .en-zh.srt beside the video");
            eprintln!("       earshot-cli fetch-models");
            ExitCode::FAILURE
        }
    }
}

fn number_after(args: &[String], flag: &str) -> Option<u32> {
    args.iter().position(|a| a == flag).and_then(|i| args.get(i + 1)).and_then(|v| v.parse().ok())
}

/// Both directions' translators, loaded when asked for; the direction follows each sentence's script.
struct Translators {
    en_zh: OpusTranslator,
    zh_en: OpusTranslator,
}

impl Translators {
    fn load() -> Result<Self, String> {
        let dir = models_dir();
        Ok(Self {
            en_zh: OpusTranslator::load(&dir, Pair::EnZh).map_err(|e| e.to_string())?,
            zh_en: OpusTranslator::load(&dir, Pair::ZhEn).map_err(|e| e.to_string())?,
        })
    }

    /// Empty for text the models don't cover (Japanese, Korean).
    fn translate(&mut self, text: &str) -> Result<String, String> {
        let translator = match Pair::for_text(text) {
            Some(Pair::EnZh) => &mut self.en_zh,
            Some(Pair::ZhEn) => &mut self.zh_en,
            None => return Ok(String::new()),
        };
        translator.translate(text).map_err(|e| e.to_string())
    }
}

/// The streaming recognizer alone (`--streaming-only`), or with SenseVoice rereading each final when its
/// model is installed.
fn make_recognizer(endpoint: EndpointConfig, streaming_only: bool) -> Result<Box<dyn Recognizer>, String> {
    let streaming = models_dir().join(STREAMING_MODEL);
    if !streaming_only && sense_voice_model_ready() {
        let sense_voice = models_dir().join(SENSE_VOICE_MODEL);
        return Ok(Box::new(
            TwoStageRecognizer::new(&streaming, &sense_voice, endpoint).map_err(|e| e.to_string())?,
        ));
    }
    Ok(Box::new(StreamingRecognizer::new(&streaming, endpoint).map_err(|e| e.to_string())?))
}

fn transcribe(
    path: &Path,
    srt: bool,
    endpoint: EndpointConfig,
    translate: bool,
    streaming_only: bool,
) -> Result<(), String> {
    let mut recognizer = make_recognizer(endpoint, streaming_only)?;
    let mut translators = if translate { Some(Translators::load()?) } else { None };
    let samples = read_mono_16k(path).map_err(|e| e.to_string())?;
    let mut transcript = Transcript::new();
    let mut chunker = Chunker::default();
    let mut chunks = chunker.push(&samples);
    chunks.push(chunker.flush());
    for chunk in chunks.iter().filter(|c| !c.is_empty()) {
        for segment in recognizer.feed(chunk).map_err(|e| e.to_string())? {
            transcript.apply(segment);
        }
    }
    for segment in recognizer.flush().map_err(|e| e.to_string())? {
        transcript.apply(segment);
    }
    if let Some(translators) = &mut translators {
        let finals: Vec<(u64, String)> =
            transcript.segments().iter().filter(|s| s.is_final()).map(|s| (s.id, s.text.clone())).collect();
        for (id, text) in finals {
            let translation = translators.translate(&text)?;
            if !translation.is_empty() {
                transcript.set_translation(id, &text, translation);
            }
        }
    }
    if srt {
        let text = if translate { SubtitleText::Bilingual } else { SubtitleText::Original };
        print!("{}", transcript.to_srt(text));
    } else {
        for segment in transcript.segments().iter().filter(|s| s.is_final()) {
            println!("[{}] {}", clock_time(segment.start_ms), segment.text);
            if let Some(translation) = &segment.translation {
                println!("        {translation}");
            }
        }
    }
    Ok(())
}

/// Live recognition: the capture thread sends chunks over a channel; this thread recognizes and prints.
fn listen(source: Source, seconds: u32, translate: bool) -> Result<(), String> {
    use std::io::Write as _;
    use std::sync::mpsc;
    use std::time::{Duration, Instant};

    let mut recognizer = make_recognizer(EndpointConfig::default(), false)?;
    let mut translators = if translate { Some(Translators::load()?) } else { None };
    let (sender, receiver) = mpsc::channel::<Vec<f32>>();
    let (notices, notice_receiver) = mpsc::channel::<Notice>();
    let mut chunker = Chunker::default();
    let capture = Capture::start(
        source,
        move |samples| {
            for chunk in chunker.push(samples) {
                let _ = sender.send(chunk);
            }
        },
        move |notice| {
            let _ = notices.send(notice);
        },
    )
    .map_err(|e| e.to_string())?;
    eprintln!("listening to {source:?} at {} Hz for {seconds} s…", capture.native_sample_rate());
    let deadline = Instant::now() + Duration::from_secs(seconds as u64);
    let mut transcript = Transcript::new();
    let mut shown_partial = String::new();
    while Instant::now() < deadline {
        while let Ok(notice) = notice_receiver.try_recv() {
            eprintln!("notice: {notice:?}");
        }
        let Ok(chunk) = receiver.recv_timeout(Duration::from_millis(200)) else { continue };
        for segment in recognizer.feed(&chunk).map_err(|e| e.to_string())? {
            let is_final = segment.is_final();
            let text = segment.text.clone();
            transcript.apply(segment);
            if is_final {
                println!(
                    "\r\x1b[2K[{}] {text}",
                    clock_time(transcript.segments().last().map_or(0, |s| s.start_ms))
                );
                if let Some(translators) = &mut translators {
                    let translation = translators.translate(&text)?;
                    if !translation.is_empty() {
                        println!("        {translation}");
                    }
                }
                shown_partial.clear();
            } else if text != shown_partial {
                print!("\r\x1b[2K… {text}");
                let _ = std::io::stdout().flush();
                shown_partial = text;
            }
        }
    }
    drop(capture);
    for segment in recognizer.flush().map_err(|e| e.to_string())? {
        if segment.is_final() {
            println!("\r\x1b[2K[{}] {}", clock_time(segment.start_ms), segment.text);
        }
    }
    Ok(())
}
