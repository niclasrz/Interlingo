//! # Safety contract
//! All pointers are borrowed for a call, aligned and valid for their stated
//! lengths. The Swift owner holds one Box until all references have drained.
//! Output buffers must be exclusive. No pointer is retained by a call.
//! The input ring and counters are concurrent. Consumer and control state
//! have separate locks that the capture thread never touches.
use crate::{
    audio::{FRAME, Input, Processor},
    session::*,
};
use std::{
    ffi::{CStr, c_char},
    panic::{AssertUnwindSafe, catch_unwind},
    ptr,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering::*},
    },
};
pub struct Engine {
    input: Input,
    processor: Mutex<Processor>,
    window: Mutex<crate::window::Windows>,
    session: Mutex<Session>,
    stopped: AtomicBool,
}
#[repr(C)]
pub struct Stats {
    elapsed: u64,
    dropped: u64,
    callbacks: u64,
    peak: u64,
    total: u64,
    lag: u64,
    skipped: u64,
    depth: u32,
    level: f32,
}
#[repr(C)]
pub struct Job {
    ticket: u64,
    segment: u64,
    start: u64,
    end: u64,
    confidence: f32,
    final_text: u32,
    provider: u32,
}
fn guard(f: impl FnOnce() -> Result<i32, Error>) -> i32 {
    catch_unwind(AssertUnwindSafe(f))
        .unwrap_or(Err(Error::Internal))
        .unwrap_or_else(|e| e as i32)
}
impl Engine {
    fn active(&self) -> Result<(), Error> {
        if self.stopped.load(Acquire) {
            Err(Error::Stopped)
        } else {
            Ok(())
        }
    }
}
// All exported symbols use the unique il_ namespace declared in Interlingo.h.
// Nullable references use the C pointer ABI. Swift guarantees valid borrows.
#[unsafe(no_mangle)]
pub extern "C" fn il_version() -> u32 {
    2
}
#[unsafe(no_mangle)]
pub extern "C" fn il_create(src: u32, dst: u32, preview: u32) -> *mut Engine {
    catch_unwind(|| {
        let session = Session::new(src.try_into()?, dst.try_into()?, preview != 0)?;
        Ok::<_, Error>(Box::into_raw(Box::new(Engine {
            input: Input::default(),
            processor: Mutex::default(),
            window: Mutex::default(),
            session: Mutex::new(session),
            stopped: false.into(),
        })))
    })
    .ok()
    .and_then(Result::ok)
    .unwrap_or(ptr::null_mut())
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn il_free(e: *mut Engine) {
    if !e.is_null() {
        // SAFETY: sole owner returns the original pointer exactly once after last use.
        let _ = catch_unwind(AssertUnwindSafe(|| drop(unsafe { Box::from_raw(e) })));
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn il_push(
    e: Option<&Engine>,
    pcm: *const f32,
    n: u32,
    ch: u32,
    rate: u32,
) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        e.active()?;
        if pcm.is_null()
            || !(1..=65536).contains(&n)
            || !(1..=32).contains(&ch)
            || !(8000..=192000).contains(&rate)
        {
            return Err(Error::Invalid);
        }
        // SAFETY: caller provides n*ch readable floats, with size bounded above.
        let input = unsafe { std::slice::from_raw_parts(pcm, (n * ch) as usize) };
        if e.input.push(input, ch as usize, rate) {
            Ok(1)
        } else {
            Err(Error::Overflow)
        }
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_timing(e: Option<&Engine>, ns: u64, lag: u64) {
    if let Some(e) = e {
        e.input.callbacks.fetch_add(1, Relaxed);
        e.input.peak_ns.fetch_max(ns, Relaxed);
        e.input.total_ns.fetch_add(ns, Relaxed);
        e.input.lag_ns.store(lag, Relaxed);
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn il_pull(
    e: Option<&Engine>,
    out: Option<&mut [i16; FRAME]>,
    time: Option<&mut u64>,
) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        e.active()?;
        let (out, time) = (out.ok_or(Error::Invalid)?, time.ok_or(Error::Invalid)?);
        let mut p = e.processor.lock().map_err(|_| Error::Internal)?;
        let Some(f) = p.next(&e.input) else {
            return Ok(0);
        };
        *out = f.pcm;
        *time = f.time_ms;
        Ok(1 + 2 * i32::from(f.start) + 4 * i32::from(f.end))
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_stats(e: Option<&Engine>, out: Option<&mut Stats>) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        let i = &e.input;
        let p = e.processor.lock().map_err(|_| Error::Internal)?;
        *out.ok_or(Error::Invalid)? = Stats {
            elapsed: p.elapsed,
            dropped: i.lost.load(Relaxed),
            callbacks: i.callbacks.load(Relaxed),
            peak: i.peak_ns.load(Relaxed),
            total: i.total_ns.load(Relaxed),
            lag: i.lag_ns.load(Relaxed),
            skipped: e.session.lock().map_err(|_| Error::Internal)?.skipped,
            depth: i.depth() as u32,
            level: p.level,
        };
        Ok(1)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_cancel(e: Option<&Engine>) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        e.stopped.store(true, Release);
        e.session.lock().map_err(|_| Error::Internal)?.cancel();
        Ok(1)
    })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn il_result(
    e: Option<&Engine>,
    text: *const c_char,
    start: u64,
    end: u64,
    confidence: f32,
    finalized: u32,
) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        if text.is_null() {
            return Err(Error::Invalid);
        }
        // SAFETY: Swift supplies a NUL-terminated string for this call only.
        let text = unsafe { CStr::from_ptr(text) }
            .to_str()
            .map_err(|_| Error::Invalid)?;
        let mut s = e.session.lock().map_err(|_| Error::Internal)?;
        s.submit(Transcript {
            text: e
                .window
                .lock()
                .map_err(|_| Error::Internal)?
                .dedup(text, finalized != 0),
            start_ms: start,
            end_ms: end,
            confidence,
            finalized: finalized != 0,
        })
        .map(i32::from)
    })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn il_job(
    e: Option<&Engine>,
    info: Option<&mut Job>,
    text: *mut u8,
    context: *mut u8,
) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        let info = info.ok_or(Error::Invalid)?;
        if text.is_null() || context.is_null() {
            return Err(Error::Invalid);
        }
        let mut s = e.session.lock().map_err(|_| Error::Internal)?;
        let Some(j) = s.take()? else { return Ok(0) };
        *info = Job {
            ticket: j.ticket,
            provider: j.provider as u32,
            segment: j.segment,
            start: j.input.start_ms,
            end: j.input.end_ms,
            confidence: j.input.confidence,
            final_text: j.input.finalized.into(),
        };
        for (string, dst) in [(&j.input.text, text), (&j.context, context)] {
            if string.len() >= 8192 {
                return Err(Error::Internal);
            }
            // SAFETY: disjoint caller-owned 8192-byte buffers and bounded sources.
            unsafe {
                ptr::copy_nonoverlapping(string.as_ptr(), dst, string.len());
                dst.add(string.len()).write(0);
            }
        }
        Ok(1)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_complete(e: Option<&Engine>, ticket: u64, success: u32) -> i32 {
    guard(|| {
        e.ok_or(Error::Invalid)?
            .session
            .lock()
            .map_err(|_| Error::Internal)?
            .complete(ticket, success != 0)
            .map(i32::from)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_cancelled(e: Option<&Engine>) -> i32 {
    i32::from(e.is_none_or(|e| e.stopped.load(Acquire)))
}
#[unsafe(no_mangle)]
pub extern "C" fn il_window(
    e: Option<&Engine>,
    out: Option<&mut [f32; 320000]>,
    info: Option<&mut Job>,
) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        e.active()?;
        let info = info.ok_or(Error::Invalid)?;
        let out = out.ok_or(Error::Invalid)?;
        let mut w = e.window.lock().map_err(|_| Error::Internal)?;
        let Some(win) = w.take() else { return Ok(0) };
        for (dst, &v) in out.iter_mut().zip(&win.pcm) {
            *dst = v as f32 / 32768.;
        }
        info.start = win.start;
        info.end = win.end;
        info.final_text = win.finalized.into();
        Ok(win.pcm.len() as i32)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_pump(e: Option<&Engine>) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        e.active()?;
        let mut p = e.processor.lock().map_err(|_| Error::Internal)?;
        let mut w = e.window.lock().map_err(|_| Error::Internal)?;
        while let Some(frame) = p.next(&e.input) {
            w.append(frame).map_err(|_| Error::Overflow)?;
        }
        Ok(1)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn il_prepare(e: Option<&Engine>, requested: u32, native: u32, context: u32) -> i32 {
    guard(|| {
        let e = e.ok_or(Error::Invalid)?;
        let mut s = e.session.lock().map_err(|_| Error::Internal)?;
        e.active()?;
        if s.state != State::Ready {
            return Err(Error::Invalid);
        }
        Ok(s.providers.acquire(requested, native != 0, context != 0)? as i32)
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn boundary_errors_and_lifetime() {
        assert!(il_create(4, 1, 0).is_null());
        assert_eq!(il_cancel(None), -1);
        for _ in 0..100 {
            let h = il_create(0, 1, 1);
            // SAFETY: test owns h until the end of this block. Null PCM is rejected.
            unsafe {
                assert_eq!(il_push(h.as_ref(), ptr::null(), 256, 1, 16000), -1);
                assert_eq!(il_cancel(h.as_ref()), 1);
                assert_eq!(il_pull(h.as_ref(), None, None), -2);
                il_free(h)
            }
        }
        assert_eq!(guard(|| panic!("test containment")), -3);
    }
}
