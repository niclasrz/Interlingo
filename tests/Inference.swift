import AVFoundation
import Foundation
import Synchronization

@main struct Inference {
  static func main() async {
    do { try await run() } catch {
      print("FAILED", error)
      exit(1)
    }
  }
  static func run() async throws {
    let args = CommandLine.arguments
    let code = args.count > 1 ? args[1] : "zh"
    let from: Language = code == "en" ? .english : (code == "de" ? .german : .mandarin)
    let dest = Language(rawValue: UInt32(args.count > 2 ? args[2] : "1") ?? 1) ?? .english
    let context = args.contains("--context")
    let repeats =
      args.compactMap { $0.hasPrefix("--repeat=") ? Int($0.dropFirst(9)) : nil }.first ?? 1
    let file = try AVAudioFile(forReading: URL(filePath: ".local/\(code).wav"))
    guard
      let buf = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
      let src = buf.floatChannelData?[0]
    else { throw Fault.format }
    try file.read(into: buf)
    var samples = Array(UnsafeBufferPointer(start: src, count: Int(buf.frameLength)))
    if args.contains("--noise") {
      var seed: UInt32 = 3
      for i in samples.indices {
        seed = 1_664_525 &* seed &+ 1_013_904_223
        samples[i] += Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.009
      }
    }
    let audio = samples + [Float](repeating: 0, count: 72000)
    let engine = try Engine(.init(from: from, to: dest), previews: true)
    let began = ProcessInfo.processInfo.systemUptime
    let ready = Mutex<Double?>(nil)
    let finals = Mutex(0)
    let service = Streaming(
      engine: engine, contextMode: context,
      recognition: args.contains("--whisper") ? .whisper : .automatic,
      manifest: try Manifest.read(URL(filePath: "models/manifests/small.json")),
      metal: !args.contains("--cpu")
    ) { event in
      let now = ProcessInfo.processInfo.systemUptime
      let ms = Int((now - (ready.withLock { $0 } ?? began)) * 1000)
      switch event {
      case .ready:
        ready.withLock { $0 = now }
        print("load", ms)
      case .heard(let s, let f, let start, let end):
        print(f ? "FINAL" : "partial", ms, start, end, s)
      case .caption(let c):
        if c.job.final { finals.withLock { $0 += 1 } }
        print(
          c.job.final ? "SUB" : "draft", ms, "cost", Int(c.latency * 1000), "fallback", c.fallback,
          c.text)
      case .meter: break
      }
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { try await service.run() }
      group.addTask {
        while ready.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
        var time = ContinuousClock.now
        for _ in 0..<repeats {
          for pos in stride(from: 0, to: audio.count - 479, by: 480) {
            try Task.checkCancellation()
            let result = audio.withUnsafeBufferPointer {
              engine.push($0.baseAddress! + pos, frames: 480, channels: 1, rate: 48000)
            }
            if result != 1 {
              print("ingress overflow", pos, engine.stats())
              throw Fault.overrun
            }
            time += .milliseconds(10)
            try await Task.sleep(until: time, clock: .continuous)
          }
        }
        try await Task.sleep(for: .seconds(context ? 5 : 2))
      }
      _ = try await group.next()
      group.cancelAll()
    }
    let stats = engine.stats()
    print(
      "finals", finals.withLock { $0 }, "ms", stats.elapsed_ms, "dropped", stats.dropped,
      "mean push ns", stats.total_ns / max(1, stats.callbacks), "peak ns", stats.peak_ns)
    guard finals.withLock({ $0 }) >= repeats, stats.dropped == 0 else { throw Fault.unavailable }
  }
}
