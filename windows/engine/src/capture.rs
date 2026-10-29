//! Capturing what the computer plays (or the microphone) with flexaudio, which wraps WASAPI loopback on
//! Windows and Core Audio process taps on the Mac, both delivering 16 kHz mono f32. A worker thread polls the
//! stream and hands every chunk to the caller; nothing heavy may happen on it, so callers queue the audio.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::Duration;

use earshot_core::SAMPLE_RATE;
use flexaudio::{Event, OutputFormat, SourceKind, StreamConfig};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    /// Everything the computer plays, except this process.
    SystemAudio,
    Microphone,
}

#[derive(Debug, thiserror::Error)]
pub enum CaptureError {
    #[error("{0} permission was refused")]
    Permission(&'static str),
    #[error("couldn't open the audio source: {0}")]
    Open(String),
    #[error("capture stopped: {0}")]
    Stopped(String),
}

/// What the capture thread noticed, for the status line.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Notice {
    /// The OS refused the permission; the stream delivers nothing.
    PermissionDenied,
    /// The source is active but the audio is all zeros, which on Windows and the Mac usually means the
    /// permission was refused without an error (see the Mac design doc, "A refused permission looks like silence").
    SilentWhileActive,
    /// The stream died; `message` says why.
    Terminal(String),
}

/// Stops the capture when dropped.
pub struct Capture {
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
    native_rate: u32,
}

impl Capture {
    /// Starts capturing `source`; `on_chunk` gets each chunk of 16 kHz mono samples on the capture thread and
    /// `on_notice` the problems, also on that thread.
    pub fn start(
        source: Source,
        mut on_chunk: impl FnMut(&[f32]) + Send + 'static,
        mut on_notice: impl FnMut(Notice) + Send + 'static,
    ) -> Result<Self, CaptureError> {
        let config = StreamConfig {
            kind: match source {
                Source::SystemAudio => SourceKind::SystemLoopback,
                Source::Microphone => SourceKind::Mic,
            },
            exclude_self: true,
            output: OutputFormat { sample_rate: SAMPLE_RATE, channels: 1 },
            ..Default::default()
        };
        let mut stream = flexaudio::open(config).map_err(|e| classify(&e))?;
        stream.start().map_err(|e| classify(&e))?;
        let native_rate = stream.native_format().0;
        let stop = Arc::new(AtomicBool::new(false));
        let stopping = Arc::clone(&stop);
        let thread = std::thread::Builder::new()
            .name("earshot-capture".into())
            .spawn(move || {
                while !stopping.load(Ordering::Relaxed) {
                    while let Some(event) = stream.poll_event() {
                        match event {
                            Event::PermissionDenied { .. } => on_notice(Notice::PermissionDenied),
                            Event::SilenceWhileSourceActive { .. } => on_notice(Notice::SilentWhileActive),
                            _ => {}
                        }
                    }
                    match stream.poll_chunk() {
                        Some(chunk) => on_chunk(&chunk.data),
                        None => {
                            if let Some(error) = stream.terminal_error() {
                                on_notice(Notice::Terminal(error.to_string()));
                                break;
                            }
                            std::thread::sleep(Duration::from_millis(5));
                        }
                    }
                }
                stream.stop();
            })
            .map_err(|e| CaptureError::Open(e.to_string()))?;
        Ok(Self { stop, thread: Some(thread), native_rate })
    }

    /// The device's own sample rate, before resampling to 16 kHz.
    pub fn native_sample_rate(&self) -> u32 {
        self.native_rate
    }

    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

impl Drop for Capture {
    fn drop(&mut self) {
        self.stop();
    }
}

fn classify(error: &flexaudio::Error) -> CaptureError {
    match error.permission() {
        Some(flexaudio::Permission::Microphone) => CaptureError::Permission("microphone"),
        Some(flexaudio::Permission::SystemAudio) => CaptureError::Permission("system audio recording"),
        _ => CaptureError::Open(error.to_string()),
    }
}
