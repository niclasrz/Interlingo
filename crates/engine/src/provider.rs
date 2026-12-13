//! Provider policy is independent of the platform implementation. Each lane
//! owns a lease, the host may share compatible weights across those leases.
use crate::session::Error;
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(i32)]
pub enum Recognizer {
    Streaming = 1,
    Windowed = 2,
}
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u32)]
pub enum Translator {
    Direct = 0,
    Context = 1,
}
pub trait TranslationProvider {
    fn select(&self, finalized: bool, backlog: usize) -> Translator;
}
#[derive(Default)]
pub struct Providers {
    pub leased: Option<Recognizer>,
    context: bool,
}
impl Providers {
    pub fn acquire(
        &mut self,
        requested: u32,
        native: bool,
        context: bool,
    ) -> Result<Recognizer, Error> {
        if self.leased.is_some() {
            return Err(Error::Invalid);
        }
        let r = match (requested, native) {
            (0 | 1, true) => Recognizer::Streaming,
            (0 | 2, _) => Recognizer::Windowed,
            _ => return Err(Error::Invalid),
        };
        self.context = context;
        self.leased = Some(r);
        Ok(r)
    }
    pub fn release(&mut self) {
        self.leased = None;
        self.context = false;
    }
}
impl TranslationProvider for Providers {
    fn select(&self, finalized: bool, backlog: usize) -> Translator {
        if self.context && finalized && backlog < 2 {
            Translator::Context
        } else {
            Translator::Direct
        }
    }
}
#[test]
fn lease_and_latency_policy() {
    let mut p = Providers::default();
    assert_eq!(p.acquire(1, false, false), Err(Error::Invalid));
    assert_eq!(p.acquire(0, false, true), Ok(Recognizer::Windowed));
    assert!(p.acquire(2, false, true).is_err());
    assert_eq!(p.select(true, 0), Translator::Context);
    assert_eq!(p.select(true, 3), Translator::Direct);
    assert_eq!(p.select(false, 0), Translator::Direct);
    p.release();
    assert_eq!(p.acquire(0, true, false), Ok(Recognizer::Streaming));
    assert_eq!(p.select(true, 0), Translator::Direct);
}
