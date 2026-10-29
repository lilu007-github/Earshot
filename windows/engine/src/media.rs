//! The sound of a video or audio file as 16 kHz mono samples, for subtitle files. symphonia reads the
//! container and decodes the codec (MP4/AAC and MKV are what video files use; MP3, WAV, OGG, FLAC too),
//! channels are averaged, and rubato resamples to the recognizer's rate.

use std::fs::File;
use std::path::Path;

use earshot_core::SAMPLE_RATE;
use rubato::{FftFixedIn, Resampler};
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::DecoderOptions;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

#[derive(Debug, thiserror::Error)]
pub enum MediaError {
    #[error("can't open {0}: {1}")]
    Open(String, String),
    #[error("{0} has no audio track")]
    NoAudio(String),
    #[error("can't decode {0}: {1}")]
    Decode(String, String),
}

/// The file's first audio track, decoded, mixed to mono and resampled to 16 kHz.
pub fn decode_to_16k_mono(path: &Path) -> Result<Vec<f32>, MediaError> {
    let name = path.display().to_string();
    let file = File::open(path).map_err(|e| MediaError::Open(name.clone(), e.to_string()))?;
    let stream = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(extension) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(extension);
    }
    let probed = symphonia::default::get_probe()
        .format(&hint, stream, &FormatOptions::default(), &MetadataOptions::default())
        .map_err(|e| MediaError::Open(name.clone(), e.to_string()))?;
    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != symphonia::core::codecs::CODEC_TYPE_NULL)
        .ok_or_else(|| MediaError::NoAudio(name.clone()))?;
    let track_id = track.id;
    let rate = track.codec_params.sample_rate.ok_or_else(|| MediaError::NoAudio(name.clone()))?;
    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .map_err(|e| MediaError::Decode(name.clone(), e.to_string()))?;

    let mut mono: Vec<f32> = Vec::new();
    let mut buffer: Option<SampleBuffer<f32>> = None;
    loop {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(symphonia::core::errors::Error::IoError(e))
                if e.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break
            }
            Err(symphonia::core::errors::Error::ResetRequired) => break,
            Err(e) => return Err(MediaError::Decode(name.clone(), e.to_string())),
        };
        if packet.track_id() != track_id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(decoded) => decoded,
            Err(symphonia::core::errors::Error::DecodeError(_)) => continue, // a damaged frame; keep going
            Err(e) => return Err(MediaError::Decode(name.clone(), e.to_string())),
        };
        let spec = *decoded.spec();
        let channels = spec.channels.count().max(1);
        let samples = buffer.get_or_insert_with(|| SampleBuffer::<f32>::new(decoded.capacity() as u64, spec));
        samples.copy_interleaved_ref(decoded);
        mono.extend(
            samples.samples().chunks(channels).map(|frame| frame.iter().sum::<f32>() / channels as f32),
        );
    }
    if mono.is_empty() {
        return Err(MediaError::NoAudio(name));
    }
    resample(&mono, rate).map_err(|e| MediaError::Decode(name, e))
}

/// `samples` at `rate`, resampled to 16 kHz (unchanged when already there).
pub fn resample(samples: &[f32], rate: u32) -> Result<Vec<f32>, String> {
    if rate == SAMPLE_RATE {
        return Ok(samples.to_vec());
    }
    let chunk = 1024;
    let mut resampler = FftFixedIn::<f32>::new(rate as usize, SAMPLE_RATE as usize, chunk, 2, 1)
        .map_err(|e| e.to_string())?;
    let mut out = Vec::with_capacity(samples.len() * SAMPLE_RATE as usize / rate as usize + 2 * chunk);
    // Whole chunks, plus one of silence to push the filter's delayed tail out; that delay is then dropped.
    let mut padded = samples.to_vec();
    padded.resize((samples.len().div_ceil(chunk) + 1) * chunk, 0.0);
    for frame in padded.chunks(chunk) {
        let result = resampler.process(&[frame], None).map_err(|e| e.to_string())?;
        out.extend_from_slice(&result[0]);
    }
    let delay = resampler.output_delay().min(out.len());
    out.drain(..delay);
    let expected = (samples.len() as u64 * SAMPLE_RATE as u64 / rate as u64) as usize;
    out.truncate(expected);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resampling_keeps_the_duration_and_the_tone() {
        // One second of a 440 Hz tone at 48 kHz.
        let rate = 48_000u32;
        let tone: Vec<f32> =
            (0..rate).map(|i| (2.0 * std::f32::consts::PI * 440.0 * i as f32 / rate as f32).sin()).collect();
        let out = resample(&tone, rate).unwrap();
        assert_eq!(out.len(), SAMPLE_RATE as usize);
        // Zero crossings of a 440 Hz tone in a second: about 880.
        let crossings = out.windows(2).filter(|w| (w[0] < 0.0) != (w[1] < 0.0)).count();
        assert!((860..=900).contains(&crossings), "{crossings}");
        assert_eq!(resample(&[0.5; 160], SAMPLE_RATE).unwrap().len(), 160);
    }
}
