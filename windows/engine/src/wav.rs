//! Reading a WAV file into 16 kHz mono samples, for file transcription and tests.

use std::path::Path;

use earshot_core::SAMPLE_RATE;

#[derive(Debug, thiserror::Error)]
pub enum WavError {
    #[error("can't read {0}: {1}")]
    Read(String, String),
    #[error("{0} is {1} Hz; only {SAMPLE_RATE} Hz is supported for now")]
    SampleRate(String, u32),
}

/// The samples of `path` as f32 in −1…1, channels averaged to mono.
pub fn read_mono_16k(path: &Path) -> Result<Vec<f32>, WavError> {
    let name = path.display().to_string();
    let mut reader = hound::WavReader::open(path).map_err(|e| WavError::Read(name.clone(), e.to_string()))?;
    let spec = reader.spec();
    if spec.sample_rate != SAMPLE_RATE {
        return Err(WavError::SampleRate(name, spec.sample_rate));
    }
    let samples: Vec<f32> = match spec.sample_format {
        hound::SampleFormat::Float => reader.samples::<f32>().filter_map(Result::ok).collect(),
        hound::SampleFormat::Int => {
            let scale = (1u32 << (spec.bits_per_sample - 1)) as f32;
            reader.samples::<i32>().filter_map(Result::ok).map(|s| s as f32 / scale).collect()
        }
    };
    Ok(to_mono(&samples, spec.channels as usize))
}

fn to_mono(samples: &[f32], channels: usize) -> Vec<f32> {
    if channels <= 1 {
        return samples.to_vec();
    }
    samples.chunks(channels).map(|frame| frame.iter().sum::<f32>() / channels as f32).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stereo_is_averaged() {
        assert_eq!(to_mono(&[1.0, 0.0, 0.5, 0.5], 2), vec![0.5, 0.5]);
        assert_eq!(to_mono(&[0.25, 0.75], 1), vec![0.25, 0.75]);
    }
}
