//! Translation runs on its own thread: a local model takes hundreds of milliseconds per sentence and must not
//! hold up capture or recognition. Finals are queued for it; the queue is bounded and drops the oldest when
//! the translator falls behind, since a subtitle that is a minute late is no use.

use std::collections::VecDeque;
use std::sync::{Condvar, Mutex};

#[derive(Debug, thiserror::Error)]
pub enum TranslateError {
    #[error("translation model missing: {0}")]
    MissingModel(String),
    #[error("the translator could not be created: {0}")]
    Create(String),
    #[error("translation failed: {0}")]
    Translate(String),
}

/// Translates one sentence at a time, blocking; the engine crate implements it.
pub trait Translator: Send {
    fn translate(&mut self, text: &str) -> Result<String, TranslateError>;
}

/// A sentence waiting to be translated: the segment it belongs to and the text at that time, so the result can
/// be dropped if the text changed meanwhile.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Job {
    pub segment_id: u64,
    pub text: String,
}

#[derive(Debug)]
struct Inner {
    jobs: VecDeque<Job>,
    closed: bool,
}

/// Bounded, oldest-dropping, with a blocking consumer; `close` wakes the consumer so its thread can end.
#[derive(Debug)]
pub struct JobQueue {
    inner: Mutex<Inner>,
    changed: Condvar,
    capacity: usize,
}

impl JobQueue {
    pub fn new(capacity: usize) -> Self {
        Self {
            inner: Mutex::new(Inner { jobs: VecDeque::new(), closed: false }),
            changed: Condvar::new(),
            capacity: capacity.max(1),
        }
    }

    /// Queues `job`; returns the job dropped to make room, if any, or `job` itself when the queue is closed.
    pub fn push(&self, job: Job) -> Option<Job> {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if inner.closed {
            return Some(job);
        }
        let dropped = if inner.jobs.len() >= self.capacity { inner.jobs.pop_front() } else { None };
        inner.jobs.push_back(job);
        drop(inner);
        self.changed.notify_one();
        dropped
    }

    /// The next job, waiting for one; None once the queue is closed and empty.
    pub fn pop(&self) -> Option<Job> {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        loop {
            if let Some(job) = inner.jobs.pop_front() {
                return Some(job);
            }
            if inner.closed {
                return None;
            }
            inner = self.changed.wait(inner).unwrap_or_else(|e| e.into_inner());
        }
    }

    pub fn len(&self) -> usize {
        self.inner.lock().unwrap_or_else(|e| e.into_inner()).jobs.len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    pub fn close(&self) {
        self.inner.lock().unwrap_or_else(|e| e.into_inner()).closed = true;
        self.changed.notify_all();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::time::Duration;

    fn job(id: u64) -> Job {
        Job { segment_id: id, text: format!("text {id}") }
    }

    #[test]
    fn the_oldest_is_dropped_when_full() {
        let queue = JobQueue::new(2);
        assert_eq!(queue.push(job(1)), None);
        assert_eq!(queue.push(job(2)), None);
        assert_eq!(queue.push(job(3)), Some(job(1)));
        assert_eq!(queue.pop().unwrap().segment_id, 2);
        assert_eq!(queue.pop().unwrap().segment_id, 3);
        assert!(queue.is_empty());
    }

    #[test]
    fn closing_drains_then_ends_the_consumer() {
        let queue = JobQueue::new(4);
        queue.push(job(1));
        queue.close();
        assert_eq!(queue.pop().unwrap().segment_id, 1);
        assert_eq!(queue.pop(), None);
        assert_eq!(queue.push(job(2)), Some(job(2)), "a closed queue hands the job back");
    }

    #[test]
    fn a_waiting_consumer_wakes_on_push_and_on_close() {
        let queue = Arc::new(JobQueue::new(4));
        let consumer = Arc::clone(&queue);
        let waiting = std::thread::spawn(move || consumer.pop().map(|j| j.segment_id));
        std::thread::sleep(Duration::from_millis(30));
        queue.push(job(7));
        assert_eq!(waiting.join().unwrap(), Some(7));

        let consumer = Arc::clone(&queue);
        let waiting = std::thread::spawn(move || consumer.pop());
        std::thread::sleep(Duration::from_millis(30));
        queue.close();
        assert_eq!(waiting.join().unwrap(), None);
    }
}
