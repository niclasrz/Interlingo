//! Optional windowed ASR. A single producer drains audio independently of
//! inference. Preserve finals and coalesce revisions before dispatch.
use crate::audio::{FRAME, Frame};
use std::collections::VecDeque;

#[derive(Default)]
pub struct Windows {
    samples: Vec<i16>,
    start: u64,
    last: usize,
    carry: bool,
    overlapping: bool,
    pending: VecDeque<Window>,
    decoding_overlap: bool,
    previous: String,
}
pub struct Window {
    pub pcm: Vec<i16>,
    pub start: u64,
    pub end: u64,
    pub finalized: bool,
    overlap: bool,
}
impl Windows {
    pub fn append(&mut self, frame: Frame) -> Result<(), ()> {
        if frame.start {
            self.samples.clear();
            self.last = 0;
            self.start = frame.time_ms;
            self.carry = false;
            self.overlapping = false;
        } else if self.carry {
            let keep = self.samples.len().min(FRAME * 32);
            self.samples.drain(..self.samples.len() - keep);
            self.start = frame.time_ms.saturating_sub(512);
            self.last = keep;
            self.carry = false;
            self.overlapping = true;
        }
        if self.samples.len() + FRAME > 320000 {
            return Err(());
        }
        self.samples.extend_from_slice(&frame.pcm);
        if !frame.end && self.samples.len() - self.last < FRAME * 80 {
            return Ok(());
        }
        self.last = self.samples.len();
        self.carry = frame.end;
        if self.pending.back().is_some_and(|w| !w.finalized) {
            self.pending.pop_back();
        }
        if self.pending.len() == 3 {
            return if frame.end { Err(()) } else { Ok(()) };
        }
        self.pending.push_back(Window {
            pcm: if frame.end && self.samples.len() < FRAME * 1125 {
                std::mem::take(&mut self.samples)
            } else {
                self.samples.clone()
            },
            start: self.start,
            end: frame.time_ms + 16,
            finalized: frame.end,
            overlap: self.overlapping,
        });
        Ok(())
    }
    pub fn take(&mut self) -> Option<Window> {
        let w = self.pending.pop_front()?;
        self.decoding_overlap = w.overlap;
        Some(w)
    }
    pub fn dedup(&mut self, text: &str, finalized: bool) -> String {
        let mut cleaned = text.trim();
        if self.decoding_overlap {
            let mut last = 0;
            for (offset, _) in cleaned.char_indices().take(32).skip(2) {
                if self.previous.ends_with(&cleaned[..offset]) {
                    last = offset;
                }
            }
            cleaned = cleaned[last..].trim();
        }
        if finalized {
            self.previous = cleaned.into();
        }
        cleaned.into()
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn frame(n: u64, start: bool, end: bool) -> Frame {
        Frame {
            start,
            end,
            pcm: [0; FRAME],
            time_ms: n * 16,
        }
    }
    #[test]
    fn overlapping_windows() {
        let mut w = Windows::default();
        for n in 0..1125 {
            w.append(frame(n, n == 0, n == 1124)).unwrap();
            if n == 79 {
                assert_eq!(w.take().unwrap().pcm.len(), 80 * FRAME);
            }
        }
        let first = w.take().unwrap();
        assert!(first.finalized);
        assert_eq!(first.pcm.len(), 1125 * FRAME);
        w.dedup("会议时间", true);
        for n in 1125..1205 {
            w.append(frame(n, false, false)).unwrap();
        }
        assert_eq!(w.take().unwrap().pcm.len(), 112 * FRAME);
        assert_eq!(w.dedup("时间到了", true), "到了");
    }
    #[test]
    fn overload_is_explicit() {
        let mut w = Windows::default();
        for n in 0..3 {
            w.append(frame(n, true, true)).unwrap();
        }
        assert_eq!(w.append(frame(4, true, true)), Err(()));
        assert_eq!(w.pending.len(), 3);
    }
}
