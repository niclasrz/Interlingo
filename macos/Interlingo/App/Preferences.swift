import Foundation
import Observation

@MainActor @Observable final class Interface {
  static let shared = Interface()
  var german = UserDefaults.standard.bool(forKey: "InterfaceGerman") {
    didSet { UserDefaults.standard.set(german, forKey: "InterfaceGerman") }
  }
}
@MainActor func tr(_ en: String, _ de: String) -> String { Interface.shared.german ? de : en }

extension Language {
  @MainActor var title: String {
    switch self {
    case .mandarin: tr("Mandarin", "Mandarin")
    case .english: tr("English", "Englisch")
    case .german: tr("German", "Deutsch")
    }
  }
}
enum Lane: Int, CaseIterable, Codable, Sendable, Identifiable {
  case remote, local
  var id: Self { self }
  @MainActor var label: String {
    self == .remote ? tr("Desktop", "Computer") : tr("Microphone", "Mikrofon")
  }
  var symbol: String { self == .remote ? "macwindow" : "mic" }
}
enum Shortcut: String, CaseIterable, Codable {
  case capture, subtitles, unlock
}
struct Options: Codable, Equatable {
  var remote = true, local = false
  var screenAudio: Bool? = nil
  var bundle = "", input = ""
  var remotePair = Pair.standard, localPair = Pair.standard.reversed
  var recognition = Recognition.automatic
  var context = false, previews = true
  var original = false, pinyin = false, labels = false, times = false, clickThrough = false
  var opacity = 0.83, fontSize = 25.0, rows = 3
  var shortcuts = true
  var recent: [Pair] = []
  subscript(lane: Lane) -> Pair {
    get { lane == .remote ? remotePair : localPair }
    set { if lane == .remote { remotePair = newValue } else { localPair = newValue } }
  }
  func enabled(_ lane: Lane) -> Bool { lane == .remote ? remote : local }
  func source(_ lane: Lane) -> Source {
    lane == .remote
      ? (screenAudio == true ? .screen(bundle) : .desktop(bundle)) : .microphone(input)
  }
  mutating func remember(_ pair: Pair) {
    recent.removeAll { $0 == pair }
    recent.insert(pair, at: 0)
    recent = Array(recent.prefix(5))
  }
}
extension Fault {
  @MainActor var message: String {
    switch self {
    case .language, .speech:
      return tr(
        "Speech model missing. Open Settings → Models to install it.",
        "Sprachmodell fehlt. Öffne Einstellungen → Modelle.")
    case .translation:
      return tr(
        "Check the language downloads in Settings → Models.",
        "Prüfe die Sprachdownloads unter Einstellungen → Modelle.")
    case .context:
      return tr(
        "The on-device language model is unavailable. Choose Apple Translation in Settings.",
        "Das lokale Sprachmodell ist nicht verfügbar. Wähle Apple Übersetzen in den Einstellungen.")
    case .device:
      return tr(
        "The audio device changed or disconnected.",
        "Das Audiogerät wurde gewechselt oder getrennt.")
    case .screenPermission:
      return tr(
        "Allow Screen & System Audio Recording in System Settings → Privacy & Security.",
        "Erlaube Bildschirm- und Systemaudioaufnahme unter Systemeinstellungen → Datenschutz & Sicherheit."
      )
    case .permission:
      return tr(
        "Allow Microphone access in System Settings → Privacy & Security.",
        "Erlaube den Mikrofonzugriff unter Systemeinstellungen → Datenschutz & Sicherheit.")
    case .tap(let code):
      return tr(
        "Audio capture failed. Check System Audio Recording access.",
        "Audioaufnahme fehlgeschlagen. Prüfe die Berechtigung zur Systemaudioaufnahme.")
        + " (\(code))"
    case .unavailable:
      return tr(
        "No audio callbacks. Check recording permission and restart the source.",
        "Kein Audiosignal. Prüfe die Aufnahmeberechtigung und starte die Quelle neu.")
    case .format:
      return tr(
        "Unsupported audio format or damaged model. Verify the download.",
        "Unbekanntes Audioformat oder beschädigtes Modell. Prüfe den Download.")
    case .overrun:
      return tr(
        "Recognition fell behind. Try a single source.",
        "Erkennung überlastet. Versuche es mit einer Quelle.")
    case .engine(let code): return tr("Engine error", "Fehler in der Verarbeitung") + " (\(code))"
    }
  }
}
