import AVFoundation
import CInterlingo
import Foundation
import Synchronization

enum Language: UInt32, CaseIterable, Codable, Identifiable, Sendable {
  case mandarin, english, german
  var id: Self { self }
  var localeID: String { ["zh-CN", "en-US", "de-DE"][Int(rawValue)] }
  var tag: String { ["zh-Hans", "en", "de"][Int(rawValue)] }
  var englishName: String { ["Simplified Chinese", "English", "German"][Int(rawValue)] }
  var language: Locale.Language { .init(identifier: tag) }
}

struct Pair: Codable, Hashable, Sendable {
  var from: Language
  var to: Language
  var reversed: Pair { .init(from: to, to: from) }
  static let standard = Pair(from: .mandarin, to: .english)
}
enum Fault: Error, Sendable {
  case screenPermission
  case engine(Int32)
  case speech(String)
  case language, translation, context, format, overrun, permission, device
  case tap(Int32)
  case unavailable
}
struct TranslationJob: Sendable {
  let ticket, segment, start, end: UInt64
  let source, context: String
  let final: Bool
  let useContext: Bool
  let confidence: Float
}
struct Meter: Sendable {
  let samples: ILStats
  let peakLevel: Float
}

// Sole owner of one Rust Box. Every callback and worker retains this wrapper.
// Rust synchronizes all shared access. Only the feed task calls next().
final class Engine: @unchecked Sendable {
  fileprivate let handle: OpaquePointer
  let pair: Pair
  init(_ pair: Pair, previews: Bool) throws {
    guard il_version() == 2,
      let p = il_create(pair.from.rawValue, pair.to.rawValue, previews ? 1 : 0)
    else { throw Fault.engine(-1) }
    handle = p
    self.pair = pair
  }
  deinit { il_free(handle) }
  func stop() { _ = il_cancel(handle) }
  @discardableResult
  func push(
    _ samples: UnsafePointer<Float>, frames: UInt32, channels: UInt32, rate: UInt32,
    hostTime: UInt64 = 0
  ) -> Int32 {
    let begin = mach_absolute_time()
    let result = il_push(handle, samples, frames, channels, rate)
    let end = mach_absolute_time()
    let lag = hostTime > 0 && begin > hostTime ? AudioConvertHostTimeToNanos(begin - hostTime) : 0
    il_timing(handle, AudioConvertHostTimeToNanos(end - begin), lag)
    return result
  }
  func prepare(_ mode: Recognition, native: Bool, context: Bool) throws -> Bool {
    let requested: UInt32 =
      switch mode {
      case .automatic: 0
      case .apple: 1
      case .whisper: 2
      }
    let selected = il_prepare(handle, requested, native ? 1 : 0, context ? 1 : 0)
    guard selected > 0 else { throw Fault.speech(pair.from.localeID) }
    return selected == 1
  }
  func pump() throws {
    let code = il_pump(handle)
    if code == -4 { throw Fault.overrun }
    if code < 0 { throw Fault.engine(code) }
  }
  func stats() -> ILStats {
    var s = ILStats()
    _ = il_stats(handle, &s)
    return s
  }
  func next(_ pcm: UnsafeMutablePointer<Int16>, time: inout UInt64) throws -> Int32 {
    let flags = il_pull(handle, pcm, &time)
    if flags < 0 { throw Fault.engine(flags) }
    return flags
  }
  @discardableResult
  func submit(_ text: String, start: UInt64, end: UInt64, confidence: Float, final: Bool) throws
    -> Bool
  {
    let result = text.withCString { il_result(handle, $0, start, end, confidence, final ? 1 : 0) }
    guard result >= 0 else { throw Fault.engine(result) }
    return result == 1
  }
  func take(_ text: inout [CChar], _ context: inout [CChar]) throws -> TranslationJob? {
    guard text.count >= 8192, context.count >= 8192 else { throw Fault.engine(-1) }
    var job = ILJob()
    let status = il_job(handle, &job, &text, &context)
    guard status >= 0 else { throw Fault.engine(status) }
    guard status == 1 else { return nil }
    return TranslationJob(
      ticket: job.ticket, segment: job.segment, start: job.start_ms, end: job.end_ms,
      source: String(
        decoding: text.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self),
      context: String(
        decoding: context.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self),
      final: job.final_text != 0, useContext: job.provider == 1, confidence: job.confidence)
  }
  func complete(_ job: TranslationJob, success: Bool) -> Bool {
    il_complete(handle, job.ticket, success ? 1 : 0) == 1
  }
}

enum Recognition: String, CaseIterable, Codable, Sendable {
  case automatic, apple, whisper
}

// An actor serializes the optional native runtime. A model is held only
// while one or both lanes have an active lease.
actor Whisper {
  static let shared = Whisper()
  private var users = 0
  private var model: OpaquePointer?
  private var pcm = [Float](repeating: 0, count: 320000)
  private var text = [CChar](repeating: 0, count: 8192)
  func acquire(_ url: URL, metal: Bool) throws {
    if model == nil {
      guard let ptr = url.withUnsafeFileSystemRepresentation({ il_model_open($0, metal ? 1 : 0) })
      else { throw Fault.speech("Whisper") }
      model = ptr
    }
    users += 1
  }
  func release() {
    users -= 1
    if users == 0 {
      il_model_close(model)
      model = nil
      pcm = Array(repeating: 0, count: 320000)
      text = Array(repeating: 0, count: 8192)
    }
  }
  func recognize(_ engine: Engine) throws -> (String, Bool, UInt64, UInt64)? {
    var job = ILJob()
    let code = String(engine.pair.from.tag.prefix(2))
    let result = code.withCString { il_recognize(model, engine.handle, $0, &pcm, &job, &text) }
    if result < 0 { throw Fault.engine(result) }
    guard result > 0 else { return nil }
    var source = String(
      decoding: text.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    if engine.pair.from == .mandarin {
      source =
        source.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false)
        ?? source
    }
    try engine.submit(
      source, start: job.start_ms, end: job.end_ms, confidence: job.confidence,
      final: job.final_text != 0)
    return (source, job.final_text != 0, job.start_ms, job.end_ms)
  }
}
