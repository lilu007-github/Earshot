//! `earshot-cli transcribe FILE.wav [--srt] [--pause-ms N] [--max-ms N]`: recognizes a 16 kHz WAV with the
//! bundled streaming model and prints the sentences with their times, or an SRT file. The two numbers override
//! the endpoint rules (silence that ends a sentence, longest sentence) for trying settings out.

use std::path::{Path, PathBuf};
use std::process::ExitCode;

use earshot_core::asr::Recognizer;
use earshot_core::chunker::Chunker;
use earshot_core::endpoint::EndpointConfig;
use earshot_core::transcript::{clock_time, SubtitleText, Transcript};
use earshot_engine::models::{models_dir, STREAMING_MODEL};
use earshot_engine::streaming::StreamingRecognizer;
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
            match transcribe(&PathBuf::from(&args[1]), srt, endpoint) {
                Ok(()) => ExitCode::SUCCESS,
                Err(error) => {
                    eprintln!("{error}");
                    ExitCode::FAILURE
                }
            }
        }
        _ => {
            eprintln!("usage: earshot-cli transcribe FILE.wav [--srt] [--pause-ms N] [--max-ms N]");
            ExitCode::FAILURE
        }
    }
}

fn number_after(args: &[String], flag: &str) -> Option<u32> {
    args.iter().position(|a| a == flag).and_then(|i| args.get(i + 1)).and_then(|v| v.parse().ok())
}

fn transcribe(path: &Path, srt: bool, endpoint: EndpointConfig) -> Result<(), String> {
    let model = models_dir().join(STREAMING_MODEL);
    let mut recognizer = StreamingRecognizer::new(&model, endpoint).map_err(|e| e.to_string())?;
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
    if srt {
        print!("{}", transcript.to_srt(SubtitleText::Original));
    } else {
        for segment in transcript.segments().iter().filter(|s| s.is_final()) {
            println!("[{}] {}", clock_time(segment.start_ms), segment.text);
        }
    }
    Ok(())
}
