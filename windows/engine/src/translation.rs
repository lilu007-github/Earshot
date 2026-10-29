//! Translation between Chinese and English on the machine: Helsinki-NLP's Opus-MT Marian models converted
//! to CTranslate2 int8 (`scripts/convert-mt-models.py`), run through ct2rs. A Marian model has two
//! SentencePiece vocabularies, so two tokenizers: the source one encodes (with the end-of-sentence token
//! the model needs to know where the input stops), the target one decodes.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::thread::JoinHandle;

use ct2rs::tokenizers::hf::Tokenizer as HfTokenizer;
use ct2rs::{Config, TranslationOptions};
use earshot_core::translate::{Job, JobQueue, TranslateError, Translator};

/// The two directions the bundled models cover.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Pair {
    EnZh,
    ZhEn,
}

impl Pair {
    /// The converted model's folder under the models directory.
    pub fn dir_name(self) -> &'static str {
        match self {
            Self::EnZh => "opus-mt-en-zh-ct2",
            Self::ZhEn => "opus-mt-zh-en-ct2",
        }
    }

    /// The direction for `text`, by its script; None for Japanese, Korean or anything else the bundled
    /// models don't cover, which stays untranslated.
    pub fn for_text(text: &str) -> Option<Self> {
        use earshot_core::text::Script;
        match earshot_core::text::script(text) {
            Script::Chinese => Some(Self::ZhEn),
            Script::Latin => Some(Self::EnZh),
            Script::Japanese | Script::Korean | Script::Other => None,
        }
    }
}

pub struct MarianTokenizer {
    source: HfTokenizer,
    target: HfTokenizer,
}

impl MarianTokenizer {
    pub fn load(dir: &Path) -> Result<Self, TranslateError> {
        let load = |name: &str| {
            HfTokenizer::from_file(dir.join(name))
                .map_err(|e| TranslateError::MissingModel(format!("{}/{name}: {e}", dir.display())))
        };
        Ok(Self { source: load("source-tokenizer.json")?, target: load("target-tokenizer.json")? })
    }
}

impl ct2rs::Tokenizer for MarianTokenizer {
    fn encode(&self, input: &str) -> anyhow::Result<Vec<String>> {
        let mut tokens = ct2rs::Tokenizer::encode(&self.source, input)?;
        tokens.push("</s>".to_owned());
        Ok(tokens)
    }

    fn decode(&self, tokens: Vec<String>) -> anyhow::Result<String> {
        ct2rs::Tokenizer::decode(&self.target, tokens)
    }
}

/// One direction's model, loaded; translates one sentence at a time.
pub struct OpusTranslator {
    translator: ct2rs::Translator<MarianTokenizer>,
    options: TranslationOptions<String, String>,
}

impl OpusTranslator {
    pub fn load(models_dir: &Path, pair: Pair) -> Result<Self, TranslateError> {
        let dir = models_dir.join(pair.dir_name());
        if !dir.join("model.bin").is_file() {
            return Err(TranslateError::MissingModel(format!(
                "no model.bin in {} (run scripts/convert-mt-models.py)",
                dir.display()
            )));
        }
        let tokenizer = MarianTokenizer::load(&dir)?;
        let config = Config { num_threads_per_replica: 2, ..Default::default() };
        let translator = ct2rs::Translator::with_tokenizer(&dir, tokenizer, &config)
            .map_err(|e| TranslateError::Create(format!("{}: {e}", dir.display())))?;
        let options = TranslationOptions { beam_size: 2, max_decoding_length: 256, ..Default::default() };
        Ok(Self { translator, options })
    }
}

impl Translator for OpusTranslator {
    fn translate(&mut self, text: &str) -> Result<String, TranslateError> {
        let text = text.trim();
        if text.is_empty() {
            return Ok(String::new());
        }
        let results = self
            .translator
            .translate_batch(&[text], &self.options, None)
            .map_err(|e| TranslateError::Translate(e.to_string()))?;
        Ok(results
            .into_iter()
            .next()
            .map(|(translation, _)| translation.trim().to_owned())
            .unwrap_or_default())
    }
}

/// A translation thread: takes jobs from `queue` and hands each result to `on_result` (segment id, the text
/// translated, the translation or the error). Ends when the queue is closed. Created once at startup and
/// kept, because on Windows a thread created after CTranslate2 initialized can hang in the loader lock.
pub fn spawn_worker(
    mut translator: Box<dyn Translator>,
    queue: Arc<JobQueue>,
    mut on_result: impl FnMut(Job, Result<String, TranslateError>) + Send + 'static,
) -> JoinHandle<()> {
    std::thread::Builder::new()
        .name("earshot-translate".into())
        .spawn(move || {
            while let Some(job) = queue.pop() {
                let result = translator.translate(&job.text);
                on_result(job, result);
            }
        })
        .expect("spawning the translation thread")
}

/// Where the bundled translation models live (next to the recognizer).
pub fn model_dir(models_dir: &Path, pair: Pair) -> PathBuf {
    models_dir.join(pair.dir_name())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_direction_follows_the_script() {
        assert_eq!(Pair::for_text("今天下午三点开会"), Some(Pair::ZhEn));
        assert_eq!(Pair::for_text("Let's meet at three"), Some(Pair::EnZh));
        assert_eq!(Pair::for_text("水曜日の午後"), None);
        assert_eq!(Pair::for_text("다음 주"), None);
    }

    #[test]
    fn a_missing_model_is_reported_with_its_path() {
        let error = OpusTranslator::load(Path::new("/nonexistent"), Pair::EnZh).err().expect("error");
        assert!(error.to_string().contains("opus-mt-en-zh-ct2"), "{error}");
    }

    /// The worker hands results back in order and stops when the queue closes.
    #[test]
    fn the_worker_drains_the_queue_then_ends() {
        struct Upper;
        impl Translator for Upper {
            fn translate(&mut self, text: &str) -> Result<String, TranslateError> {
                Ok(text.to_uppercase())
            }
        }
        let queue = Arc::new(JobQueue::new(8));
        let (sender, receiver) = std::sync::mpsc::channel();
        let worker = spawn_worker(Box::new(Upper), Arc::clone(&queue), move |job, result| {
            sender.send((job.segment_id, result.unwrap())).unwrap();
        });
        queue.push(Job { segment_id: 1, text: "a".into() });
        queue.push(Job { segment_id: 2, text: "b".into() });
        queue.close();
        worker.join().unwrap();
        let results: Vec<_> = receiver.iter().collect();
        assert_eq!(results, vec![(1, "A".to_owned()), (2, "B".to_owned())]);
    }
}
