import Foundation
import ScreenCaptureKit

@main struct CaptureTest {
  static func main() async {
    let args = CommandLine.arguments
    if args.count < 2 {
      print("Inputs", Hardware.inputs())
      print("Applications", Hardware.apps().map(\.id))
      return
    }
    do {
      let engine = try Engine(.standard, previews: true)
      defer { print("Final metrics", engine.stats()) }
      let source: Source =
        args[1] == "mic"
        ? .microphone("") : (args.contains("--screen") ? .screen(args[1]) : .desktop(args[1]))
      print("Test source", source)
      let ready = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
      let received = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
      let service = Streaming(engine: engine, contextMode: false) { e in
        switch e {
        case .ready: ready.continuation.yield(())
        case .heard(let s, let f, _, _):
          if f {
            print("Final length", s.count, "known tokens", s.contains("开会"), s.contains("明天"))
          }
        case .meter(let m):
          if m.peakLevel > 0.001 && m.samples.callbacks % 5 == 0 {
            print("Meter", m.peakLevel, m.samples.elapsed_ms)
          }
        case .caption(let c):
          if c.job.final { print("Recognized meeting", c.text.lowercased().contains("meet")) }
          // Check only known fixture tokens. Never print live speech.
          if c.job.final && c.job.source.contains("开会") && c.text.lowercased().contains("meet") {
            print("fixture recognized and translated", c.latency)
            received.continuation.yield(())
          }
        }
      }
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await service.run() }
        group.addTask {
          for await _ in ready.stream { break }
          try await source.capture(engine) { print("Capturing") }
        }
        group.addTask {
          if args[1] == "mic" {
            try await Task.sleep(for: .seconds(3))
          } else {
            for await _ in received.stream { break }
          }
        }
        group.addTask {
          for t in 0..<18 {
            try await Task.sleep(for: .seconds(1))
            if t == 0 || t == 6 || t == 10, !args[1].isEmpty {
              print("Core Audio process selection", Hardware.targets(args[1]))
              if args.contains("--screen") {
                let matching = try await SCShareableContent.current.applications.filter {
                  Hardware.matches($0.bundleIdentifier, args[1])
                }
                print("ScreenCaptureKit bundles", matching.map { $0.bundleIdentifier })
              }
            }
          }
          throw Fault.unavailable
        }
        _ = try await group.next()
        group.cancelAll()
      }
      let s = engine.stats()
      print("stats", s)
      guard s.callbacks > 0 else { throw Fault.unavailable }
    } catch {
      print("FAIL", error)
      exit(1)
    }
  }
}
