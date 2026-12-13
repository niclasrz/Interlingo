//! Providers exchange owned requests by pull, with no foreign callbacks.
use crate::provider::{Providers, TranslationProvider, Translator};
use std::collections::VecDeque;
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Language {
    Mandarin,
    English,
    German,
}
impl TryFrom<u32> for Language {
    type Error = Error;
    fn try_from(n: u32) -> Result<Self, Error> {
        match n {
            0 => Ok(Self::Mandarin),
            1 => Ok(Self::English),
            2 => Ok(Self::German),
            _ => Err(Error::Invalid),
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
pub enum Error {
    Invalid = -1,
    Stopped = -2,
    Internal = -3,
    Overflow = -4,
}
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum State {
    Ready,
    Streaming,
    Cancelled,
}
#[derive(Debug, Clone)]
pub struct Transcript {
    pub text: String,
    pub start_ms: u64,
    pub end_ms: u64,
    pub confidence: f32,
    pub finalized: bool,
}
pub trait RecognitionSink {
    fn submit(&mut self, result: Transcript) -> Result<bool, Error>;
}
#[derive(Debug, Clone)]
pub struct Request {
    pub provider: Translator,
    pub ticket: u64,
    pub segment: u64,
    pub input: Transcript,
    pub source: Language,
    pub target: Language,
    pub context: String,
}
pub trait TranslationQueue {
    fn take(&mut self) -> Result<Option<Request>, Error>;
    fn complete(&mut self, ticket: u64, success: bool) -> Result<bool, Error>;
}
pub struct Session {
    pub providers: Providers,
    pub state: State,
    source: Language,
    target: Language,
    previews: bool,
    segment: u64,
    ticket: u64,
    committed_until: u64,
    previous: String,
    preview_at: u64,
    pending: VecDeque<(u64, Transcript)>,
    inflight: Option<Request>,
    recent: VecDeque<String>,
    pub skipped: u64,
}
impl Session {
    pub fn new(source: Language, target: Language, previews: bool) -> Result<Self, Error> {
        if source == target {
            return Err(Error::Invalid);
        }
        Ok(Self {
            source,
            target,
            previews,
            state: State::Ready,
            providers: Providers::default(),
            segment: 1,
            ticket: 0,
            committed_until: 0,
            previous: String::new(),
            preview_at: 0,
            pending: VecDeque::with_capacity(8),
            inflight: None,
            recent: VecDeque::with_capacity(4),
            skipped: 0,
        })
    }
    pub fn cancel(&mut self) {
        self.state = State::Cancelled;
        self.providers.release();
        self.previous.clear();
        self.pending.clear();
        self.inflight = None;
        self.recent.clear();
    }
    fn live(&self) -> Result<(), Error> {
        if self.state == State::Cancelled {
            Err(Error::Stopped)
        } else {
            Ok(())
        }
    }
}
impl RecognitionSink for Session {
    fn submit(&mut self, mut input: Transcript) -> Result<bool, Error> {
        self.live()?;
        if input.text.len() > 4096 || input.end_ms < input.start_ms || input.text.contains('\0') {
            return Err(Error::Invalid);
        }
        if input.text.trim().is_empty()
            || (self.committed_until > 0 && input.end_ms <= self.committed_until)
        {
            return Ok(false);
        }
        self.state = State::Streaming;
        let id = self.segment;
        if input.finalized {
            self.committed_until = input.end_ms;
            self.segment += 1;
            self.previous.clear();
            self.preview_at = 0;
        } else {
            if !self.previews {
                return Ok(false);
            }
            let stable: String = self
                .previous
                .chars()
                .zip(input.text.chars())
                .take_while(|(a, b)| a == b)
                .map(|(c, _)| c)
                .collect();
            self.previous = input.text.clone();
            let threshold = if self.source == Language::Mandarin {
                3
            } else {
                8
            };
            let punctuated = input
                .text
                .ends_with(['。', '！', '？', '.', '!', '?', '，', ',']);
            if (!punctuated && stable.chars().count() < threshold)
                || (self.preview_at > 0 && input.end_ms.saturating_sub(self.preview_at) < 550)
            {
                return Ok(false);
            }
            if !punctuated {
                input.text = stable;
            }
            self.preview_at = input.end_ms;
        }
        self.pending.retain(|(s, _)| *s != id);
        if self.pending.len() == 8 {
            if !input.finalized {
                return Ok(false);
            }
            self.pending.pop_front();
            self.skipped += 1;
        }
        self.pending.push_back((id, input));
        Ok(true)
    }
}
impl TranslationQueue for Session {
    fn take(&mut self) -> Result<Option<Request>, Error> {
        self.live()?;
        if self.inflight.is_some() {
            return Ok(None);
        }
        let Some((segment, input)) = self.pending.pop_front() else {
            return Ok(None);
        };
        self.ticket += 1;
        let job = Request {
            provider: self.providers.select(input.finalized, self.pending.len()),
            segment,
            input,
            ticket: self.ticket,
            source: self.source,
            target: self.target,
            context: self
                .recent
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>()
                .join("\n"),
        };
        self.inflight = Some(job.clone());
        Ok(Some(job))
    }
    fn complete(&mut self, ticket: u64, success: bool) -> Result<bool, Error> {
        self.live()?;
        if self.inflight.as_ref().is_none_or(|r| r.ticket != ticket) {
            return Ok(false);
        }
        let Some(job) = self.inflight.take() else {
            return Ok(false);
        };
        if !job.input.finalized
            && (self.segment != job.segment || self.pending.iter().any(|(s, _)| *s == job.segment))
        {
            return Ok(false);
        }
        if job.input.finalized {
            if self.recent.len() == 4 {
                self.recent.pop_front();
            }
            self.recent
                .push_back(job.input.text.chars().take(256).collect());
        }
        Ok(success)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn make() -> Session {
        Session::new(Language::Mandarin, Language::English, true).unwrap()
    }
    fn t(text: &str, end_ms: u64, finalized: bool) -> Transcript {
        Transcript {
            text: text.into(),
            start_ms: 0,
            end_ms,
            confidence: 0.9,
            finalized,
        }
    }
    #[test]
    fn stability_revisions_and_duplicate_final() {
        let mut s = make();
        assert!(!s.submit(t("今天下午", 200, false)).unwrap());
        assert!(s.submit(t("今天下雨", 400, false)).unwrap());
        let job = s.take().unwrap().unwrap();
        assert_eq!(job.input.text, "今天下");
        assert!(s.submit(t("今天下雨吗？", 900, true)).unwrap());
        assert!(!s.complete(job.ticket, true).unwrap());
        assert!(!s.submit(t("今天下雨吗？", 900, true)).unwrap());
        let j = s.take().unwrap().unwrap();
        assert_eq!(j.segment, job.segment);
        assert!(s.complete(j.ticket, true).unwrap());
        assert!(s.submit(t("今天下雨吗？", 2000, true)).unwrap());
    }
    #[test]
    fn cancellation_and_isolation() {
        let mut s = make();
        s.submit(t("你好", 300, true)).unwrap();
        let r = s.take().unwrap().unwrap();
        s.cancel();
        assert_eq!(s.complete(r.ticket, true), Err(Error::Stopped));
        assert_eq!(s.submit(t("你好", 310, true)), Err(Error::Stopped));
        assert!(s.inflight.is_none() && s.pending.is_empty() && s.recent.is_empty());
        let mut fresh = make();
        assert!(!fresh.complete(r.ticket, true).unwrap());
        assert_eq!(fresh.state, State::Ready);
    }
    #[test]
    fn overload_order_and_context() {
        let mut s = make();
        for n in 1..=40 {
            s.submit(t(&format!("{n}"), n, true)).unwrap();
        }
        assert_eq!(s.skipped, 32);
        for n in 33..=40 {
            let r = s.take().unwrap().unwrap();
            assert_eq!(n, r.segment);
            assert!(s.take().unwrap().is_none());
            assert!(!s.complete(999, true).unwrap());
            if n == 40 {
                assert_eq!(r.context, "36\n37\n38\n39");
            }
            assert!(s.complete(r.ticket, true).unwrap());
        }
    }
    #[test]
    fn model_lease_and_invalid_inputs() {
        assert!(Session::new(Language::English, Language::English, false).is_err());
        let mut s = make();
        assert_eq!(s.submit(t(&"x".repeat(4097), 3, true)), Err(Error::Invalid));
        s.submit(t("test", 5, true)).unwrap();
        let r = s.take().unwrap().unwrap();
        assert!(!s.complete(r.ticket, false).unwrap());
        assert!(s.inflight.is_none());
    }
}
