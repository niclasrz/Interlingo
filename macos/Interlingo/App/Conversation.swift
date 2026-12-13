import AppKit
import Foundation
import Observation

struct Line: Identifiable, Sendable {
  struct Key: Hashable {
    let run: UUID
    let segment: UInt64
  }
  let id: Key
  let lane: Lane
  let text, source: String
  let final: Bool
  let date: Date
  let mandarin: Bool
  let pinyin: String?
  let confidence: Float
}
struct LaneStatus {
  var active = false
  var meter: Meter?
  var lastTranslation: Double?
  var lastFinal: UInt64 = 0
  var partial = ""
  var fallback = false
}
enum Phase: Equatable { case idle, preparing, running, paused }
typealias AudioDriver =
  @Sendable (Source, Engine, @escaping @Sendable () async -> Void) async throws -> Void
@MainActor @Observable final class Conversation {
  var options: Options {
    didSet {
      if let data = try? JSONEncoder().encode(options) {
        defaults.set(data, forKey: "Configuration.1")
      }
      if oldValue.clickThrough != options.clickThrough {
        overlay.interactive = !options.clickThrough
      }
      if oldValue.shortcuts != options.shortcuts { configureKeys() }
    }
  }
  private(set) var phase = Phase.idle
  private(set) var lines = [Line]()
  private(set) var revision = 0
  private(set) var status = [Lane: LaneStatus]()
  var problem: String?
  var apps = [AudioChoice]()
  var inputs = [AudioChoice]()
  var overlayVisible = false
  var installing = false
  @ObservationIgnored let overlay = Subtitles()
  @ObservationIgnored private let keys = HotKeys()
  @ObservationIgnored private var tasks = [Lane: Task<Void, Never>]()
  @ObservationIgnored private var engines = [Lane: Engine]()
  @ObservationIgnored private var runs = [Lane: UUID]()
  @ObservationIgnored private let driver: AudioDriver
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var retry: [Lane: Int] = [:]
  @ObservationIgnored var teardown: Task<Void, Never>?
  init(
    defaults: UserDefaults = .standard,
    driver: @escaping AudioDriver = { source, engine, active in
      try await source.capture(engine, active: active)
    }
  ) {
    self.driver = driver
    self.defaults = defaults
    options =
      defaults.data(forKey: "Configuration.1").flatMap {
        try? JSONDecoder().decode(Options.self, from: $0)
      } ?? Options()
  }
  var busy: Bool { phase == .running || phase == .preparing }
  var canStart: Bool { !installing && (options.local || options.remote) && !busy }
  var capturing: Bool { status.values.contains(where: { $0.active }) }
  var statusText: String {
    switch phase {
    case .idle: tr("Ready", "Bereit")
    case .preparing: tr("Preparing audio…", "Audio wird vorbereitet …")
    case .paused: tr("Paused", "Pausiert")
    case .running: tr("Listening", "Hört zu")
    }
  }
  func refreshDevices() async {
    apps = Hardware.apps()
    inputs = await Task.detached { Hardware.inputs().map(\.choice) }.value
  }
  func configureKeys() {
    keys.disable()
    if options.shortcuts {
      let success = keys.enable { [weak self] action in
        guard let self else { return }
        switch action {
        case .capture: self.toggle()
        case .subtitles: self.toggleOverlay()
        case .unlock: self.unlock()
        }
      }
      if !success {
        problem = tr(
          "A global shortcut is already in use.", "Ein globales Tastenkürzel ist bereits belegt.")
      }
    }
  }
  func toggleOverlay() {
    overlayVisible.toggle()
    if overlayVisible { overlay.show(self) } else { overlay.hide() }
  }
  func unlock() {
    options.clickThrough = false
    if !overlayVisible { toggleOverlay() }
    overlay.recenter()
  }
  func toggle() { if busy { pause() } else { start() } }
  func start() {
    guard canStart else { return }
    problem = nil
    phase = .preparing
    retry.removeAll()
    for lane in Lane.allCases where options.enabled(lane) {
      let pair = options[lane]
      options.remember(pair)
      launch(lane)
    }
  }
  private func launch(_ lane: Lane) {
    let id = UUID()
    let settings = options
    let pair = options[lane]
    let source = settings.source(lane)
    let engine: Engine
    do { engine = try Engine(pair, previews: settings.previews) } catch {
      stop()
      problem = Fault.engine(-1).message
      return
    }
    engines[lane] = engine
    runs[lane] = id
    status[lane] = LaneStatus()
    let prior = teardown
    let driver = self.driver
    let deliver: Emit = { [weak self] event in
      await self?.accept(event, lane: lane, id: id)
    }
    tasks[lane] = Task.detached(priority: .userInitiated) { [weak self] in
      await prior?.value
      guard !Task.isCancelled else { return }
      do {
        try await Self.run(
          engine, driver: driver, settings: settings, source: source, deliver: deliver
        ) { [weak self] in
          await self?.activated(lane, id: id)
        }
      } catch {
        if !Task.isCancelled { await self?.failed(error, lane: lane, id: id) }
      }
    }
  }
  nonisolated private static func run(
    _ engine: Engine, driver: @escaping AudioDriver, settings: Options, source: Source,
    deliver: @escaping Emit, active: @escaping @Sendable () async -> Void
  ) async throws {
    let (ready, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    defer {
      signal.finish()
      engine.stop()
    }
    let service = Streaming(
      engine: engine, contextMode: settings.context, recognition: settings.recognition
    ) { event in
      if case .ready = event { signal.yield(()) }
      await deliver(event)
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { try await service.run() }
      group.addTask {
        for await _ in ready {
          try Task.checkCancellation()
          try await driver(source, engine, active)
          return
        }
      }
      _ = try await group.next()
      group.cancelAll()
    }
  }
  private func activated(_ lane: Lane, id: UUID) {
    guard runs[lane] == id else { return }
    status[lane]?.active = true
    phase = .running
  }
  private func accept(_ event: StreamEvent, lane: Lane, id: UUID) {
    guard runs[lane] == id else { return }
    switch event {
    case .ready: break
    case .meter(let value):
      status[lane]?.meter = value
      if value.samples.elapsed_ms > 10000 { retry[lane] = 0 }
    case .heard(let text, let final, _, _):
      if options.original { status[lane]?.partial = final ? "" : text }
    case .caption(let c):
      let pair = options[lane]
      let chinese = pair.from == .mandarin ? c.job.source : (pair.to == .mandarin ? c.text : nil)
      let key = Line.Key(run: id, segment: c.job.segment)
      let line = Line(
        id: key, lane: lane, text: c.text, source: c.job.source, final: c.job.final,
        date: lines.first(where: { $0.id == key })?.date ?? .now,
        mandarin: chinese != nil,
        pinyin: options.pinyin ? chinese?.applyingTransform(.mandarinToLatin, reverse: false) : nil,
        confidence: c.job.confidence)
      if let position = lines.firstIndex(where: { $0.id == key }) {
        lines[position] = line
      } else {
        lines.append(line)
      }
      if lines.count > 80 { lines.removeFirst(lines.count - 80) }
      revision += 1
      status[lane]?.lastTranslation = c.latency
      status[lane]?.fallback = c.fallback
      if c.job.final { status[lane]?.lastFinal = c.job.end }
    }
  }
  private func failed(_ error: Error, lane: Lane, id: UUID) {
    guard runs[lane] == id else { return }
    lines.removeAll { $0.id.run == id && !$0.final }
    let fault = error as? Fault ?? .unavailable
    status[lane] = nil
    engines[lane] = nil
    tasks[lane] = nil
    runs[lane] = nil
    if case .device = fault, retry[lane, default: 0] < 4 {
      retry[lane, default: 0] += 1
      runs[lane] = id
      phase = capturing ? .running : .preparing
      tasks[lane] = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled, self?.runs[lane] == id else { return }
        self?.launch(lane)
      }
      return
    }
    problem = lane.label + " · " + fault.message
    if tasks.isEmpty { phase = .paused } else { phase = capturing ? .running : .preparing }
  }
  private func halt() {
    runs.removeAll()
    let draining = Array(tasks.values)
    for e in engines.values { e.stop() }
    for task in draining { task.cancel() }
    tasks.removeAll()
    engines.removeAll()
    status.removeAll()
    let prior = teardown
    if !draining.isEmpty {
      teardown = Task.detached {
        await prior?.value
        for task in draining { await task.value }
      }
    }
    lines.removeAll { !$0.final }
  }
  func pause() {
    guard busy else { return }
    halt()
    phase = .paused
  }
  func stop() {
    halt()
    lines.removeAll()
    revision += 1
    phase = .idle
    problem = nil
  }
  func clear() {
    let resume = busy
    stop()
    if resume { start() }
  }
  func shutdown() {
    stop()
    keys.disable()
    overlay.hide()
    overlayVisible = false
  }
}
