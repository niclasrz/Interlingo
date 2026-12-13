import AVFoundation
import AppKit
import Foundation
import SwiftUI
import Synchronization
import Testing

@testable import Interlingo

@Test func pairsAndSources() {
  var options = Options()
  #expect(options.remotePair.reversed == options.localPair)
  options.local = true
  options.bundle = "com.tencent.xinWeChat"
  #expect(options.source(.remote) == .desktop(options.bundle))
  #expect(options.source(.local) == .microphone(""))
  #expect(Hardware.matches("com.google.Chrome.helper", "com.google.Chrome"))
  #expect(!Hardware.matches("com.google.ChromeOther", "com.google.Chrome"))
  #expect(Hardware.matches("com.tencent.flue.WeChatAppEx", "com.tencent.xinWeChat"))
  #expect(!Hardware.matches("com.tencent.flue.WeChatAppEx", "com.google.Chrome"))
  for a in Language.allCases {
    for b in Language.allCases where a != b { options.remember(.init(from: a, to: b)) }
  }
  #expect(options.recent.count == 5)
}
@Test func noninteractivePermissions() async {
  #expect(await Source.authorize(.authorized))
  #expect(!(await Source.authorize(.denied)))
  #expect(!(await Source.authorize(.restricted)))
}
@Test func bridge() throws {
  #expect(throws: Fault.self) { try Engine(Pair(from: .english, to: .english), previews: false) }
  for _ in 0..<100 {
    let engine = try Engine(.standard, previews: true)
    var text = [CChar](repeating: 0, count: 8192)
    var context = text
    #expect(try engine.submit("小明明天来吗？", start: 10, end: 1230, confidence: 0.91, final: true))
    let job = try #require(try engine.take(&text, &context))
    #expect(job.source == "小明明天来吗？")
    #expect(job.context.isEmpty)
    #expect(engine.complete(job, success: true))
    #expect(!engine.complete(job, success: true))
    engine.stop()
    #expect(throws: Fault.self) { try engine.take(&text, &context) }
  }
}
@Test func timeMapping() {
  let map = Timeline()
  map.append(index: 0, time: 4000)
  map.append(index: 1, time: 4320)
  let t = CMTime(value: 16, timescale: 1000)
  #expect(map.convert(t, end: true) == 4016)
  #expect(map.convert(t, end: false) == 4320)
}
@Test func integrity() throws {
  let manifest = try Manifest.read(
    URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "models/manifests/small.json"))
  #expect(manifest.languages.contains("de"))
  #expect(throws: Fault.self) { try manifest.verify(URL(filePath: #filePath)) }
}
private let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent()
private func defaults() throws -> UserDefaults {
  let key = "net.sortexnetwork.interlingo.test." + UUID().uuidString
  return try #require(UserDefaults(suiteName: key))
}
@MainActor private func render<V: View>(_ view: V, size: NSSize, name: String) throws {
  MainActor.assumeIsolated {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
      host.cacheDisplay(in: host.bounds, to: bitmap)
      try? bitmap.representation(using: .png, properties: [:])?.write(
        to: root.appending(path: ".local/" + name + ".png"))
    }
  }
}
@Suite(.serialized) @MainActor struct AppTests {
  @Test func preferences() throws {
    let store = try defaults()
    let first = Conversation(defaults: store)
    first.options.pinyin = true
    first.options.fontSize = 31
    first.options.remotePair = .standard.reversed
    let restored = Conversation(defaults: store)
    #expect(restored.options == first.options)
    #expect(restored.lines.isEmpty)
    #expect(restored.phase == .idle)
  }
  @Test func panel() throws {
    _ = NSApplication.shared
    let model = Conversation(defaults: try defaults())
    model.toggleOverlay()
    let panel = try #require(model.overlay.panel)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.level == .floating)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(panel.isVisible)
    model.options.clickThrough = true
    #expect(panel.ignoresMouseEvents)
    model.unlock()
    #expect(!panel.ignoresMouseEvents)
    model.shutdown()
    #expect(!panel.isVisible)
    #expect(panel.contentView == nil)
  }
  @Test func rapidStop() async throws {
    let m = Conversation(defaults: try defaults()) { _, _, _ in throw CancellationError() }
    for _ in 0..<25 {
      m.start()
      #expect(m.phase == .preparing)
      m.pause()
      #expect(m.phase == .paused && !m.capturing)
      m.stop()
      #expect(m.phase == .idle && m.lines.isEmpty)
    }
    m.shutdown()
    await m.teardown?.value
    #expect(m.problem == nil)
  }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["INTERLINGO_INFERENCE"] == "1"))
  func simultaneousInference() async throws {
    _ = NSApplication.shared
    let count = Mutex(0)
    let model = Conversation(defaults: try defaults()) { source, engine, active in
      let code = source.input == nil ? "zh" : "en"
      let file = try AVAudioFile(forReading: root.appending(path: ".local/" + code + ".wav"))
      guard
        let b = AVAudioPCMBuffer(
          pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
        let data = b.floatChannelData?[0]
      else { throw Fault.format }
      try file.read(into: b)
      let input =
        Array(UnsafeBufferPointer(start: data, count: Int(b.frameLength)))
        + Array(repeating: Float.zero, count: 144000)
      count.withLock { $0 += 1 }
      defer { count.withLock { $0 -= 1 } }
      await active()
      var t = ContinuousClock.now
      for i in stride(from: 0, to: input.count - 479, by: 480) {
        try Task.checkCancellation()
        let r = input.withUnsafeBufferPointer {
          engine.push($0.baseAddress! + i, frames: 480, channels: 1, rate: 48000)
        }
        guard r == 1 else { throw Fault.overrun }
        t += .milliseconds(10)
        try await Task.sleep(until: t, clock: .continuous)
      }
      try await Task.sleep(for: .seconds(15))
    }
    model.options.local = true
    model.options.pinyin = true
    model.options.original = true
    model.start()
    defer { model.shutdown() }
    let deadline = ContinuousClock.now + .seconds(15)
    while model.lines.filter(\.final).count < 2 && ContinuousClock.now < deadline
      && model.problem == nil
    {
      try await Task.sleep(for: .milliseconds(80))
    }
    #expect(model.problem == nil)
    #expect(model.phase == .running)
    #expect(count.withLock { $0 } == 2)
    let remote = try #require(model.lines.first { $0.lane == .remote && $0.final })
    let local = try #require(model.lines.first { $0.lane == .local && $0.final })
    #expect(
      remote.text.lowercased().contains("meeting") || remote.text.lowercased().contains("meet"))
    #expect(remote.source.contains("开会"))
    #expect(remote.pinyin?.contains("míng") == true)
    #expect(local.text.contains("明天"))
    let turn = try #require(ReplyRequest(lines: model.lines, options: model.options))
    #expect(turn.id == remote.id)
    let suggestions = try await ReplyGenerator.suggestions(for: turn)
    #expect(suggestions.count == 3)
    #expect(suggestions.contains { $0.characters == "能晚一点吗？" })
    #expect(model.status.values.allSatisfy { $0.meter?.samples.dropped == 0 })
    try render(MainView(model: model), size: NSSize(width: 760, height: 560), name: "dual")
    model.pause()
    await model.teardown?.value
    #expect(count.withLock { $0 } == 0)
    #expect(model.phase == .paused && model.lines.count == 2)
    #expect(ReplyRequest(lines: model.lines, options: model.options) == turn)
    model.clear()
    #expect(ReplyRequest(lines: model.lines, options: model.options) == nil)
    #expect(model.lines.isEmpty && model.phase == .idle)
  }
}

@MainActor @Suite(.serialized) struct LiveTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["INTERLINGO_BROWSER"] == "1"))
  func browserToPanel() async throws {
    _ = NSApplication.shared
    let model = Conversation(defaults: try defaults())
    model.options.screenAudio = ProcessInfo.processInfo.environment["INTERLINGO_CORE_AUDIO"] != "1"
    model.options.bundle = ProcessInfo.processInfo.environment["TEST_BUNDLE"] ?? ""
    let window = NSWindow(
      contentRect: NSRect(x: 100, y: 120, width: 760, height: 530),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "Interlingo"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: MainView(model: model))
    window.orderFrontRegardless()
    model.toggleOverlay()
    model.overlay.recenter()
    let original = try #require(model.overlay.panel?.frame)
    model.start()
    defer {
      model.shutdown()
      window.close()
    }
    let deadline = ContinuousClock.now + .seconds(18)
    while model.lines.allSatisfy({ !$0.final }) && model.problem == nil
      && ContinuousClock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(80))
    }
    #expect(model.problem == nil)
    let hits = model.lines.filter {
      $0.final && $0.source.contains("开会") && $0.text.lowercased().contains("meet")
    }
    try #require(hits.count == 1)
    let metrics = try #require(model.status[.remote]?.meter?.samples)
    print(
      "Browser acceptance ms", metrics.elapsed_ms, "callbacks", metrics.callbacks, "mean ns",
      metrics.total_ns / max(1, metrics.callbacks), "peak ns", metrics.peak_ns, "input delay ns",
      metrics.lag_ns)
    #expect(metrics.dropped == 0)
    let panel = try #require(model.overlay.panel)
    #expect(panel.isVisible && window.isVisible)
    try await Task.sleep(for: .milliseconds(300))
    #expect(panel.frame.size == original.size)
    #expect(panel.frame.height <= 190)
    // Render only this known fixture after matching its content.
    if model.lines.count == 1, let view = panel.contentView,
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    {
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let image = try #require(bitmap.representation(using: .png, properties: [:]))
      try image.write(to: root.appending(path: ".local/fixture-panel.png"))
    }
    model.stop()
    await model.teardown?.value
    #expect(model.lines.isEmpty && !model.capturing)
  }
}
