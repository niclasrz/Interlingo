import AVFoundation
import AppKit

@main struct FixturePlayer {
  @MainActor static func main() throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let window = NSWindow(
      contentRect: .init(x: 180, y: 180, width: 380, height: 90), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.title = "Interlingo • Mandarin fixture playback"
    window.orderFrontRegardless()
    let player = try AVAudioPlayer(contentsOf: URL(filePath: CommandLine.arguments[1]))
    player.prepareToPlay()
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(4))
      guard player.play() else { exit(1) }
      try? await Task.sleep(for: .seconds(9))
      app.terminate(nil)
    }
    app.run()
  }
}
