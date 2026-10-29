//! One live session: capture → chunks → recognizer thread → transcript → the window, with finals queued for
//! the translation thread. Threads are created when the session starts and joined when it stops; the
//! translation thread is created once at startup (a thread created after CTranslate2 initialized can hang in
//! Windows' loader lock) and kept for the life of the app.

use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use earshot_core::asr::Recognizer;
use earshot_core::chunker::Chunker;
use earshot_core::endpoint::EndpointConfig;
use earshot_core::segment::Segment;
use earshot_core::transcript::Transcript;
use earshot_core::translate::{Job, JobQueue, TranslateError, Translator};
use earshot_engine::capture::{Capture, Notice, Source};
use earshot_engine::download::sense_voice_model_ready;
use earshot_engine::models::{models_dir, SENSE_VOICE_MODEL, STREAMING_MODEL};
use earshot_engine::offline::TwoStageRecognizer;
use earshot_engine::streaming::StreamingRecognizer;
use earshot_engine::translation::{OpusTranslator, Pair};
use serde::Serialize;

/// What the windows show: the newest segments and the state line.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub segments: Vec<Segment>,
    pub status: String,
    pub listening: bool,
}

/// Sent to the windows whenever the transcript or the state changes.
pub trait Sink: Send + Sync + 'static {
    fn changed(&self, snapshot: Snapshot);
}

/// Both directions, loaded once; the direction follows each sentence.
struct BothWays {
    en_zh: OpusTranslator,
    zh_en: OpusTranslator,
}

impl Translator for BothWays {
    /// Empty for text the models don't cover (Japanese, Korean), which then stays untranslated.
    fn translate(&mut self, text: &str) -> Result<String, TranslateError> {
        match Pair::for_text(text) {
            Some(Pair::EnZh) => self.en_zh.translate(text),
            Some(Pair::ZhEn) => self.zh_en.translate(text),
            None => Ok(String::new()),
        }
    }
}

struct Shared {
    transcript: Transcript,
    status: String,
    listening: bool,
}

pub struct Session {
    shared: Arc<Mutex<Shared>>,
    sink: Arc<dyn Sink>,
    queue: Arc<JobQueue>,
    translation_thread: Option<JoinHandle<()>>,
    capture: Option<Capture>,
    recognizer_thread: Option<JoinHandle<()>>,
    stop_recognizer: Option<mpsc::Sender<()>>,
    pub translate: Arc<Mutex<bool>>,
}

/// How many recent segments the overlay gets.
const TAIL: usize = 4;

impl Session {
    pub fn new(sink: Arc<dyn Sink>) -> Self {
        let shared = Arc::new(Mutex::new(Shared {
            transcript: Transcript::new(),
            status: "Ready".into(),
            listening: false,
        }));
        let queue = Arc::new(JobQueue::new(16));
        let translation_thread =
            Self::start_translation(Arc::clone(&shared), Arc::clone(&sink), Arc::clone(&queue));
        Self {
            shared,
            sink,
            queue,
            translation_thread: Some(translation_thread),
            capture: None,
            recognizer_thread: None,
            stop_recognizer: None,
            translate: Arc::new(Mutex::new(true)),
        }
    }

    /// The translation thread loads both models when it starts and warms them up, then waits for jobs.
    fn start_translation(
        shared: Arc<Mutex<Shared>>,
        sink: Arc<dyn Sink>,
        queue: Arc<JobQueue>,
    ) -> JoinHandle<()> {
        std::thread::Builder::new()
            .name("earshot-translate".into())
            .spawn(move || {
                let dir = models_dir();
                let mut translator =
                    match (OpusTranslator::load(&dir, Pair::EnZh), OpusTranslator::load(&dir, Pair::ZhEn)) {
                        (Ok(en_zh), Ok(zh_en)) => BothWays { en_zh, zh_en },
                        (Err(error), _) | (_, Err(error)) => {
                            Self::set_status(&shared, &sink, format!("Translation unavailable: {error}"));
                            while queue.pop().is_some() {}
                            return;
                        }
                    };
                let _ = translator.translate("Hello.");
                while let Some(job) = queue.pop() {
                    match translator.translate(&job.text) {
                        Ok(translation) if translation.is_empty() => {}
                        Ok(translation) => {
                            let mut guard = shared.lock().unwrap_or_else(|e| e.into_inner());
                            if guard.transcript.set_translation(job.segment_id, &job.text, translation) {
                                let snapshot = Self::snapshot_of(&guard);
                                drop(guard);
                                sink.changed(snapshot);
                            }
                        }
                        Err(error) => {
                            Self::set_status(&shared, &sink, format!("Translation failed: {error}"))
                        }
                    }
                }
            })
            .expect("translation thread")
    }

    fn set_status(shared: &Arc<Mutex<Shared>>, sink: &Arc<dyn Sink>, status: String) {
        let mut guard = shared.lock().unwrap_or_else(|e| e.into_inner());
        guard.status = status;
        let snapshot = Self::snapshot_of(&guard);
        drop(guard);
        sink.changed(snapshot);
    }

    fn snapshot_of(shared: &Shared) -> Snapshot {
        Snapshot {
            segments: shared.transcript.tail(TAIL).to_vec(),
            status: shared.status.clone(),
            listening: shared.listening,
        }
    }

    pub fn snapshot(&self) -> Snapshot {
        Self::snapshot_of(&self.shared.lock().unwrap_or_else(|e| e.into_inner()))
    }

    pub fn is_listening(&self) -> bool {
        self.shared.lock().unwrap_or_else(|e| e.into_inner()).listening
    }

    /// Starts capturing `source`; the recognizer runs on its own thread.
    pub fn start(&mut self, source: Source) -> Result<(), String> {
        if self.capture.is_some() {
            return Ok(());
        }
        let streaming = models_dir().join(STREAMING_MODEL);
        // SenseVoice rereads each final when its model is there; the streaming model alone otherwise.
        let mut recognizer: Box<dyn Recognizer> = if sense_voice_model_ready() {
            let sense_voice = models_dir().join(SENSE_VOICE_MODEL);
            Box::new(
                TwoStageRecognizer::new(&streaming, &sense_voice, EndpointConfig::default())
                    .map_err(|e| e.to_string())?,
            )
        } else {
            Box::new(
                StreamingRecognizer::new(&streaming, EndpointConfig::default()).map_err(|e| e.to_string())?,
            )
        };
        let (chunk_sender, chunks) = mpsc::channel::<Vec<f32>>();
        let (notice_sender, notices) = mpsc::channel::<Notice>();
        let (stop_sender, stop) = mpsc::channel::<()>();
        let mut chunker = Chunker::default();
        let capture = Capture::start(
            source,
            move |samples| {
                for chunk in chunker.push(samples) {
                    let _ = chunk_sender.send(chunk);
                }
            },
            move |notice| {
                let _ = notice_sender.send(notice);
            },
        )
        .map_err(|e| e.to_string())?;
        {
            let mut guard = self.shared.lock().unwrap_or_else(|e| e.into_inner());
            guard.transcript.clear();
            guard.listening = true;
            guard.status = "Listening…".into();
        }
        self.sink.changed(self.snapshot());
        let shared = Arc::clone(&self.shared);
        let sink = Arc::clone(&self.sink);
        let queue = Arc::clone(&self.queue);
        let translate = Arc::clone(&self.translate);
        let thread = std::thread::Builder::new()
            .name("earshot-recognize".into())
            .spawn(move || {
                let mut last_emit = Instant::now() - Duration::from_secs(1);
                loop {
                    if stop.try_recv().is_ok() {
                        break;
                    }
                    while let Ok(notice) = notices.try_recv() {
                        let status = match notice {
                            Notice::PermissionDenied => "Permission refused: allow system audio / microphone capture in the system settings".to_owned(),
                            Notice::SilentWhileActive => "Sound is playing, but none of it is being heard; check the capture permission".to_owned(),
                            Notice::Terminal(message) => format!("Capture stopped: {message}"),
                        };
                        Self::set_status(&shared, &sink, status);
                    }
                    let Ok(chunk) = chunks.recv_timeout(Duration::from_millis(100)) else { continue };
                    let updates = match recognizer.feed(&chunk) {
                        Ok(updates) => updates,
                        Err(error) => {
                            Self::set_status(&shared, &sink, format!("Recognition failed: {error}"));
                            break;
                        }
                    };
                    if updates.is_empty() {
                        continue;
                    }
                    let has_final = Self::apply(&shared, &queue, *translate.lock().unwrap_or_else(|e| e.into_inner()), updates);
                    // Partials are throttled to ten a second; a final is shown at once.
                    if has_final || last_emit.elapsed() >= Duration::from_millis(100) {
                        last_emit = Instant::now();
                        sink.changed(Self::snapshot_of(&shared.lock().unwrap_or_else(|e| e.into_inner())));
                    }
                }
                if let Ok(updates) = recognizer.flush() {
                    Self::apply(&shared, &queue, *translate.lock().unwrap_or_else(|e| e.into_inner()), updates);
                }
                let mut guard = shared.lock().unwrap_or_else(|e| e.into_inner());
                guard.listening = false;
                guard.status = "Ready".into();
                let snapshot = Self::snapshot_of(&guard);
                drop(guard);
                sink.changed(snapshot);
            })
            .map_err(|e| e.to_string())?;
        self.capture = Some(capture);
        self.recognizer_thread = Some(thread);
        self.stop_recognizer = Some(stop_sender);
        Ok(())
    }

    /// Applies the recognizer's updates; finals go to the translation queue. Returns whether one was final.
    fn apply(
        shared: &Arc<Mutex<Shared>>,
        queue: &Arc<JobQueue>,
        translate: bool,
        updates: Vec<Segment>,
    ) -> bool {
        let mut has_final = false;
        let mut guard = shared.lock().unwrap_or_else(|e| e.into_inner());
        for segment in updates {
            if segment.is_final() {
                has_final = true;
                if translate {
                    queue.push(Job { segment_id: segment.id, text: segment.text.clone() });
                }
            }
            guard.transcript.apply(segment);
        }
        has_final
    }

    pub fn stop(&mut self) {
        if let Some(mut capture) = self.capture.take() {
            capture.stop();
        }
        if let Some(stop) = self.stop_recognizer.take() {
            let _ = stop.send(());
        }
        if let Some(thread) = self.recognizer_thread.take() {
            let _ = thread.join();
        }
    }

    pub fn transcript(&self) -> Transcript {
        self.shared.lock().unwrap_or_else(|e| e.into_inner()).transcript.clone()
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.stop();
        self.queue.close();
        if let Some(thread) = self.translation_thread.take() {
            let _ = thread.join();
        }
    }
}
