import Speech
import SwiftUI
import Translation

@MainActor @Observable final class Assets {
  var installed = Set<Language>()
  var pairs = [Pair: LanguageAvailability.Status]()
  var whisper = false
  var verifying = false
  var pending: Task<Void, Never>?
  var progress: Double?
  var failed = false
  var selection: TranslationSession.Configuration?
  var token = UUID()
  func refresh(_ options: Options) async {
    var speech = Set<Language>()
    for lang in Language.allCases {
      if (try? await Streaming.transcriber(for: lang)) != nil { speech.insert(lang) }
    }
    installed = speech
    var available = [Pair: LanguageAvailability.Status]()
    for pair in [options.remotePair, options.localPair] {
      available[pair] = await LanguageAvailability().status(
        from: pair.from.language, to: pair.to.language)
    }
    pairs = available
    verifying = true
    whisper = await Task.detached {
      do {
        let m = try Manifest.read()
        try m.verify(m.location)
        return true
      } catch { return false }
    }.value
    verifying = false
  }
  func perform(
    _ model: Conversation,
    operation: @escaping @Sendable (@escaping @Sendable (Double) async -> Void) async throws -> Void
  ) {
    guard !model.installing else { return }
    let id = UUID()
    token = id
    failed = false
    model.installing = true
    progress = nil
    pending = Task { [weak self] in
      do {
        try await operation { [weak self] value in await self?.update(value, id: id) }
      } catch {
        if !Task.isCancelled { self?.failed = true }
      }
      guard self?.token == id else { return }
      self?.pending = nil
      model.installing = false
      await self?.refresh(model.options)
    }
  }
  func update(_ value: Double, id: UUID) {
    if token == id, pending != nil { progress = value }
  }
  func cancel(_ model: Conversation) {
    token = UUID()
    pending?.cancel()
    pending = nil
    selection = nil
    model.installing = false
  }
  nonisolated static func install(
    _ language: Language, _ progress: @escaping @Sendable (Double) async -> Void
  ) async throws {
    guard
      let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: language.localeID))
    else { throw Fault.language }
    let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    guard try await AssetInventory.reserve(locale: locale) else { throw Fault.language }
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      let monitor = Task {
        while !Task.isCancelled {
          await progress(request.progress.fractionCompleted)
          try await Task.sleep(for: .milliseconds(250))
        }
      }
      defer { monitor.cancel() }
      try await withTaskCancellationHandler {
        try await request.downloadAndInstall()
      } onCancel: {
        request.progress.cancel()
      }
    }
  }
}

struct ModelsView: View {
  let model: Conversation
  @State private var assets = Assets()
  @State private var deleting = false
  func finished(_ success: Bool) async {
    assets.failed = !success
    assets.selection = nil
    model.installing = false
    await assets.refresh(model.options)
  }
  var body: some View {
    Form {
      Section(tr("Apple speech", "Apple-Spracherkennung")) {
        ForEach(Language.allCases) { language in
          LabeledContent(language.title) {
            if assets.installed.contains(language) {
              Label(tr("Installed", "Installiert"), systemImage: "checkmark.circle")
            } else {
              Button(tr("Download", "Laden")) {
                assets.perform(model) { progress in try await Assets.install(language, progress) }
              }
            }
          }
        }
        Text(
          tr(
            "Apple manages speech and translation downloads. Size varies by language. If a speech download stalls, cancel and use Whisper.",
            "Apple verwaltet Sprach- und Übersetzungsdownloads. Die Grösse hängt von der Sprache ab. Bei Problemen kannst du abbrechen und Whisper nutzen."
          )
        ).font(.caption).foregroundStyle(.secondary)
      }.disabled(model.installing || model.busy)
      Section(tr("Apple Translation", "Apple Übersetzen")) {
        ForEach(Lane.allCases) { lane in
          if model.options.enabled(lane) {
            let pair = model.options[lane]
            LabeledContent(pair.from.title + " → " + pair.to.title) {
              if assets.pairs[pair] == .installed {
                Label(tr("Installed", "Installiert"), systemImage: "checkmark.circle")
              } else if assets.pairs[pair] == .supported {
                Button(tr("Prepare…", "Vorbereiten …")) {
                  model.installing = true
                  assets.failed = false
                  assets.selection = .init(source: pair.from.language, target: pair.to.language)
                }
              } else {
                Text(tr("Unavailable", "Nicht verfügbar"))
              }
            }
          }
        }
      }.disabled(model.installing || model.busy)
      Section("Whisper Small · 190 MB · MIT") {
        HStack {
          Text(
            assets.verifying
              ? tr("Checking…", "Prüfung …")
              : (assets.whisper
                ? tr("Verified", "Geprüft")
                : tr("Optional • Hugging Face", "Optional • Hugging Face")))
          Spacer()
          if assets.whisper {
            Button(tr("Delete", "Löschen"), role: .destructive) { deleting = true }
              .confirmationDialog(
                tr("Delete the local Whisper model?", "Lokales Whisper-Modell löschen?"),
                isPresented: $deleting
              ) {
                Button(tr("Delete", "Löschen"), role: .destructive) {
                  assets.perform(model) { _ in
                    try FileManager.default.removeItem(at: Manifest.read().location)
                  }
                }
              }
          } else {
            Button(tr("Download", "Laden")) {
              assets.perform(model) { progress in try await Manifest.read().install(progress) }
            }
          }
        }.disabled(model.installing || model.busy || assets.verifying)
        if model.installing {
          HStack {
            if let progress = assets.progress {
              ProgressView(value: progress)
            } else {
              ProgressView().controlSize(.small)
            }
            Button(tr("Cancel", "Abbrechen")) { assets.cancel(model) }
          }
        } else if assets.failed {
          Text(
            tr(
              "Installation failed. Check network and disk space, then retry.",
              "Installation fehlgeschlagen. Prüfe Netzwerk und Speicherplatz und versuche es erneut."
            )
          ).foregroundStyle(.red)
        }
      }
      Button(tr("Check again", "Erneut prüfen")) { Task { await assets.refresh(model.options) } }
        .disabled(model.installing)
    }.formStyle(.grouped)
      .task { await assets.refresh(model.options) }
      .translationTask(assets.selection) { @Sendable session in
        let success: Bool
        do {
          try await session.prepareTranslation()
          success = true
        } catch { success = false }
        if !Task.isCancelled { await finished(success) }
      }
      .onDisappear { if model.installing { assets.cancel(model) } }
  }
}
