import Foundation
import Speech

@main struct Installer {
  static func main() async throws {
    for code in CommandLine.arguments.dropFirst() {
      guard
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: code))
      else { continue }
      let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
      if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        print("Requesting Apple speech assets", locale, request.progress.totalUnitCount)
        try await request.downloadAndInstall()
      }
      print(
        locale, await AssetInventory.status(forModules: [module]),
        await module.availableCompatibleAudioFormats)
    }
  }
}
