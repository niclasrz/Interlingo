import AVFoundation
import Foundation
import FoundationModels
import Speech
import Translation

@main struct Probe {
  static func main() async {
    print("Microphone:", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
    print("Language model:", SystemLanguageModel.default.availability)
    print("Speech:", SpeechTranscriber.isAvailable, await SpeechTranscriber.installedLocales)
    let languages = ["zh-Hans", "en", "de"]
    for (i, name) in ["zh-CN", "en-US", "de-DE"].enumerated() {
      if let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: name))
      {
        let m = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        print(
          locale, await AssetInventory.status(forModules: [m]),
          await m.availableCompatibleAudioFormats)
      }
      for t in languages where t != languages[i] {
        let a = Locale.Language(identifier: languages[i])
        let b = Locale.Language(identifier: t)
        let status = await LanguageAvailability().status(from: a, to: b)
        print(name, t, status)
        if status == .installed {
          let s = TranslationSession(installedSource: a, target: b)
          let start = Date()
          do {
            print(
              try await s.translate(
                [
                  "明天三点可以开会吗？", "Can we meet at three tomorrow?",
                  "Können wir uns morgen um drei treffen?",
                ][i]
              ).targetText, Date().timeIntervalSince(start))
          } catch { print(error) }
        }
      }
    }
  }
}
