import AVFoundation
import Foundation

@main struct MicrophoneTest {
  static func main() async {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      print("Microphone not authorized")
      exit(2)
    }
    do {
      let engine = try Engine(.standard.reversed, previews: false)
      let uid = CommandLine.arguments.dropFirst().first ?? ""
      let capture = Task {
        try await Source.microphone(uid).capture(engine) { print("Microphone test active") }
      }
      for i in 0..<150 {
        if i % 25 == 0 {
          print(
            "Input", try Hardware.device(""), "callbacks", engine.stats().callbacks, "drops",
            engine.stats().dropped)
        }
        try await Task.sleep(for: .milliseconds(20))
        var pcm = [Int16](repeating: 0, count: 256)
        var ts: UInt64 = 0
        while try engine.next(&pcm, time: &ts) > 0 {}
      }
      capture.cancel()
      do { try await capture.value } catch is CancellationError {}
      let stats = engine.stats()
      engine.stop()
      print("Callback count", stats.callbacks, "duration", stats.elapsed_ms, "drops", stats.dropped)
      guard stats.callbacks > 0, stats.dropped == 0 else { throw Fault.unavailable }
    } catch {
      print("FAILED", error)
      exit(1)
    }
  }
}
