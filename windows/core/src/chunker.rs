//! Capture delivers audio in whatever sizes the device likes; recognizers prefer steady chunks. The chunker
//! takes any number of samples and hands back whole chunks, keeping the remainder for next time.

/// 100 ms at 16 kHz: short enough for live subtitles, long enough not to call the recognizer for every buffer.
pub const CHUNK_SAMPLES: usize = 1_600;

#[derive(Debug)]
pub struct Chunker {
    size: usize,
    pending: Vec<f32>,
}

impl Default for Chunker {
    fn default() -> Self {
        Self::new(CHUNK_SAMPLES)
    }
}

impl Chunker {
    pub fn new(size: usize) -> Self {
        Self { size: size.max(1), pending: Vec::with_capacity(size.max(1) * 2) }
    }

    /// Adds `samples`; returns every whole chunk now available, in order.
    pub fn push(&mut self, samples: &[f32]) -> Vec<Vec<f32>> {
        self.pending.extend_from_slice(samples);
        let whole = self.pending.len() / self.size;
        let mut chunks = Vec::with_capacity(whole);
        for _ in 0..whole {
            chunks.push(self.pending.drain(..self.size).collect());
        }
        chunks
    }

    /// Whatever is left, as a last short chunk (for the end of a file); empty if nothing.
    pub fn flush(&mut self) -> Vec<f32> {
        std::mem::take(&mut self.pending)
    }

    pub fn pending_samples(&self) -> usize {
        self.pending.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hands_back_whole_chunks_and_keeps_the_rest() {
        let mut chunker = Chunker::new(4);
        assert!(chunker.push(&[1.0, 2.0, 3.0]).is_empty());
        let chunks = chunker.push(&[4.0, 5.0, 6.0, 7.0, 8.0, 9.0]);
        assert_eq!(chunks, vec![vec![1.0, 2.0, 3.0, 4.0], vec![5.0, 6.0, 7.0, 8.0]]);
        assert_eq!(chunker.pending_samples(), 1);
        assert_eq!(chunker.flush(), vec![9.0]);
        assert_eq!(chunker.pending_samples(), 0);
    }

    #[test]
    fn the_default_chunk_is_a_tenth_of_a_second() {
        assert_eq!(CHUNK_SAMPLES as u32 * 10, crate::SAMPLE_RATE);
        let mut chunker = Chunker::default();
        assert_eq!(chunker.push(&vec![0.0; CHUNK_SAMPLES]).len(), 1);
    }
}
