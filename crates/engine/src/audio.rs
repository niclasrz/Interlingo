//! Mono ingress from a platform tap. The consumer owns the DSP state.
use crossbeam_queue::ArrayQueue;
use std::{
    collections::VecDeque,
    sync::atomic::{AtomicU64, Ordering::Relaxed},
};
const N: usize = 512;
pub const FRAME: usize = 256;
const BLOCKS: usize = 96;
const TAPS: usize = 64;
const PHASES: usize = 128;
struct Block {
    data: [f32; N],
    len: usize,
    rate: u32,
}
pub struct Input {
    queue: ArrayQueue<Block>,
    pub lost: AtomicU64,
    pub callbacks: AtomicU64,
    pub peak_ns: AtomicU64,
    pub total_ns: AtomicU64,
    pub lag_ns: AtomicU64,
}
impl Default for Input {
    fn default() -> Self {
        Self {
            queue: ArrayQueue::new(BLOCKS),
            lost: 0.into(),
            callbacks: 0.into(),
            peak_ns: 0.into(),
            total_ns: 0.into(),
            lag_ns: 0.into(),
        }
    }
}
impl Input {
    pub fn depth(&self) -> usize {
        self.queue.len()
    }
    /// Accept interleaved floats. A planar source can pass one mono plane.
    pub fn push(&self, samples: &[f32], channels: usize, rate: u32) -> bool {
        if !(8000..=192000).contains(&rate)
            || !(1..=32).contains(&channels)
            || !samples.len().is_multiple_of(channels)
        {
            return false;
        }
        let mut complete = true;
        for chunk in samples.chunks(N * channels) {
            let mut block = Block {
                data: [0.; N],
                len: chunk.len() / channels,
                rate,
            };
            if channels == 1 {
                block.data[..chunk.len()].copy_from_slice(chunk);
            } else {
                for (out, frame) in block.data.iter_mut().zip(chunk.chunks_exact(channels)) {
                    *out = frame.iter().sum::<f32>() / channels as f32;
                }
            }
            if let Err(b) = self.queue.push(block) {
                self.lost.fetch_add(b.len as u64, Relaxed);
                complete = false;
            }
        }
        complete
    }
}
// Causal, windowed sinc. Rebuild coefficients off the callback only on rate change.
#[derive(Default)]
struct Converter {
    rate: u32,
    phase: u32,
    cursor: usize,
    history: Vec<f32>,
    table: Vec<[f32; TAPS]>,
}
impl Converter {
    fn configure(&mut self, rate: u32) {
        self.rate = rate;
        self.phase = 0;
        self.cursor = 0;
        self.history = vec![0.; TAPS * 2];
        let cutoff = 0.91 * (16000.0 / rate as f64).min(1.);
        self.table = (0..PHASES)
            .map(|p| {
                let mut coeff = [0.; TAPS];
                for (i, v) in coeff.iter_mut().enumerate() {
                    let x = i as f64 - (TAPS / 2) as f64 + p as f64 / PHASES as f64;
                    let a = std::f64::consts::PI * x;
                    let window = 0.5 + 0.5 * (2. * a / TAPS as f64).cos();
                    *v = (window
                        * if x == 0. {
                            cutoff
                        } else {
                            (a * cutoff).sin() / a
                        }) as f32;
                }
                let sum = coeff.iter().sum::<f32>();
                for v in &mut coeff {
                    *v /= sum
                }
                coeff
            })
            .collect();
    }
    fn run(&mut self, data: &[f32], mut output: impl FnMut(i16)) {
        for &value in data {
            let value = if value.is_finite() {
                value.clamp(-1., 1.)
            } else {
                0.
            };
            self.history[self.cursor] = value;
            self.history[self.cursor + TAPS] = value;
            self.cursor = (self.cursor + 1) % TAPS;
            self.phase += 16000;
            while self.phase >= self.rate {
                self.phase -= self.rate;
                let row = &self.table[self.phase as usize * PHASES / 16000];
                let window = &self.history[self.cursor..self.cursor + TAPS];
                let x = window.iter().zip(row).map(|(a, b)| a * b).sum::<f32>();
                output((x * 32768.).round() as i16);
            }
        }
    }
}
#[derive(Clone)]
pub struct Frame {
    pub pcm: [i16; FRAME],
    pub end: bool,
    pub start: bool,
    pub time_ms: u64,
}
#[derive(Default)]
struct Gate {
    pre: VecDeque<Frame>,
    silent: u16,
    active: u16,
    hits: u8,
    clock: u64,
}
impl Gate {
    fn advance(&mut self, pcm: [i16; FRAME], speech: bool, out: &mut VecDeque<Frame>) {
        let mut frame = Frame {
            pcm,
            end: false,
            start: false,
            time_ms: self.clock,
        };
        self.clock += 16;
        if self.active == 0 {
            if self.pre.len() == 15 {
                self.pre.pop_front();
            }
            self.pre.push_back(frame);
            self.hits = if speech { self.hits + 1 } else { 0 };
            if self.hits >= 2 {
                if let Some(first) = self.pre.front_mut() {
                    first.start = true;
                }
                out.extend(self.pre.drain(..));
                self.hits = 0;
                self.active = 1;
                self.silent = 0;
            }
        } else {
            self.active += 1;
            self.silent = if speech { 0 } else { self.silent + 1 };
            // Shorten endpoint delay on long turns. Ask the streaming model to
            // commit at a safety limit without dropping audio or resetting it.
            if self.silent >= if self.active > 500 { 18 } else { 32 } {
                frame.end = true;
                self.active = 0;
            } else if self.active >= 1125 {
                frame.end = true;
                self.active = 1;
            }
            out.push_back(frame);
        }
    }
}

pub struct Processor {
    converter: Converter,
    detector: earshot::Detector,
    gate: Gate,
    ready: VecDeque<Frame>,
    pcm: [i16; FRAME],
    length: usize,
    pub level: f32,
    pub elapsed: u64,
}
impl Default for Processor {
    fn default() -> Self {
        Self {
            converter: Converter::default(),
            detector: earshot::Detector::default(),
            gate: Gate::default(),
            ready: VecDeque::with_capacity(20),
            pcm: [0; FRAME],
            length: 0,
            level: 0.,
            elapsed: 0,
        }
    }
}
impl Processor {
    pub fn next(&mut self, input: &Input) -> Option<Frame> {
        for _ in 0..BLOCKS {
            if !self.ready.is_empty() {
                break;
            }
            let b = input.queue.pop()?;
            if self.converter.rate != b.rate {
                self.converter.configure(b.rate);
            }
            self.converter.run(&b.data[..b.len], |s| {
                self.pcm[self.length] = s;
                self.length += 1;
                if self.length == FRAME {
                    self.elapsed += 16;
                    self.length = 0;
                    let rms = (self.pcm.iter().map(|&v| (v as f32).powi(2)).sum::<f32>()
                        / FRAME as f32)
                        .sqrt()
                        / 32768.;
                    self.level = (self.level * 0.87).max(rms);
                    let speech =
                        self.detector.predict(&self.pcm[..]).as_f32() >= 0.42 && rms > 0.00025;
                    self.gate.advance(self.pcm, speech, &mut self.ready);
                }
            });
        }
        self.ready.pop_front()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn downmix_and_overflow() {
        let x = Input::default();
        assert!(!x.push(&[1.], 2, 48000));
        assert!(x.push(&[1., -1., 0.4, 0.8], 2, 44100));
        assert_eq!(x.queue.pop().unwrap().data[..2], [0., 0.6]);
        assert!(!x.push(&vec![0.; N * BLOCKS + 9], 1, 48000));
        assert_eq!(x.lost.load(Relaxed), 9);
        assert_eq!(x.depth(), BLOCKS);
    }
    #[test]
    fn resampling_and_alias_rejection() {
        for rate in [8000, 16000, 44100, 48000, 96000] {
            for hz in [500., 12000.] {
                if hz >= rate as f32 / 2. {
                    continue;
                }
                let mut c = Converter::default();
                c.configure(rate);
                let s: Vec<_> = (0..rate)
                    .map(|i| (std::f32::consts::TAU * i as f32 * hz / rate as f32).sin())
                    .collect();
                let mut out = vec![];
                for chunk in s.chunks(217) {
                    c.run(chunk, |v| out.push(v))
                }
                assert_eq!(out.len(), 16000);
                let max = out[160..].iter().map(|v| v.unsigned_abs()).max().unwrap();
                if hz < 1000. {
                    assert!(max > 31000)
                } else {
                    assert!(max < 800)
                }
            }
        }
    }
    #[test]
    fn invalid_samples_and_clipping() {
        let mut c = Converter::default();
        c.configure(16000);
        let mut o = vec![];
        c.run(&[f32::NAN; 200], |v| o.push(v));
        assert_eq!(o, [0; 200]);
        c.run(&[5.; 200], |v| o.push(v));
        assert_eq!(o.last(), Some(&32767));
    }
    #[test]
    fn silence_does_not_trigger_asr() {
        let x = Input::default();
        let mut p = Processor::default();
        for _ in 0..1000 {
            assert!(x.push(&[0.; 480], 1, 48000));
            assert!(p.next(&x).is_none());
        }
        assert_eq!(p.gate.pre.len(), 15);
    }
    #[test]
    fn preroll_and_pause() {
        let mut g = Gate::default();
        let mut q = VecDeque::new();
        for i in 0..100 {
            g.advance([i; FRAME], (40..50).contains(&i), &mut q);
        }
        assert!(q.front().unwrap().start);
        assert_eq!(q.front().unwrap().pcm[0], 27);
        assert!(q.back().unwrap().end);
        assert_eq!(q.back().unwrap().pcm[0], 81);
    }
}
