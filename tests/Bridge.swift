import AVFoundation
import Foundation

@main struct Check {
  static func main() throws {
    let engine = try Engine(.standard, previews: true)
    let file = try AVAudioFile(forReading: URL(filePath: ".local/zh.wav"))
    guard
      let b = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length) + 48000),
      let data = b.floatChannelData?[0]
    else { throw Fault.format }
    try file.read(into: b)
    data.advanced(by: Int(b.frameLength)).initialize(repeating: 0, count: 48000)
    var out = [Int16](repeating: 0, count: 256)
    var time: UInt64 = 0
    var speech = 0
    var ends = 0
    let start = Date()
    for pos in stride(from: 0, to: Int(b.frameLength) + 48000 - 479, by: 480) {
      guard engine.push(data + pos, frames: 480, channels: 1, rate: 48000) == 1 else {
        throw Fault.overrun
      }
      while true {
        let flags = try engine.next(&out, time: &time)
        if flags == 0 { break }
        if flags & 2 != 0 { print("speech start", time) }
        if flags & 4 != 0 {
          ends += 1
          print("endpoint", time)
        }
        speech += 1
      }
    }
    let s = engine.stats()
    print(
      "speech frames", speech, "elapsed ms", s.elapsed_ms, "dropped", s.dropped, "mean push ns",
      s.total_ns / max(1, s.callbacks), "wall", Date().timeIntervalSince(start))
    guard speech > 100, ends > 0 else { throw Fault.format }
    try engine.submit("你好", start: 0, end: 500, confidence: 1, final: true)
    var src = [CChar](repeating: 0, count: 8192)
    var ctx = src
    guard let r = try engine.take(&src, &ctx), r.source == "你好", engine.complete(r, success: true)
    else { throw Fault.engine(-1) }
    engine.stop()
  }
}
