import AppKit
import SwiftUI

// Start the roomier layout with a fresh frame, then let macOS restore user resizes.
private let mainWindowID = "main-v2"

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  let conversation = Conversation()
  func applicationDidFinishLaunching(_ notification: Notification) { conversation.configureKeys() }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    conversation.shutdown()
    guard let pending = conversation.teardown else { return .terminateNow }
    Task {
      await pending.value
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}

@main struct InterlingoApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  var body: some Scene {
    Window("Interlingo", id: mainWindowID) {
      MainView(model: delegate.conversation)
        .containerBackground(for: .window) {
          WindowBackdrop()
        }
    }
    .defaultSize(width: 1080, height: 720)
    .windowResizability(.contentSize)
    #if APP_STORE
    .commands {
      CommandGroup(after: .help) {
        Link(tr("Privacy Policy", "Datenschutzerklärung"),
             destination: URL(string: "https://interlingo.sortexnetwork.com/privacy/")!)
      }
    }
    #endif
    Settings { PreferencesView(model: delegate.conversation).tint(.indigo) }
    MenuBarExtra {
      MenuCommands(model: delegate.conversation)
    } label: {
      Label(
        delegate.conversation.statusText,
        systemImage: delegate.conversation.capturing ? "waveform.circle.fill" : "captions.bubble")
    }
  }
}

private struct WindowBackdrop: NSViewRepresentable {
  func makeNSView(context: Context) -> BackdropView {
    let view = BackdropView()
    view.material = .popover
    view.blendingMode = .behindWindow
    // Keep the desktop material visible while the user is in a call or chat window.
    view.state = .active
    return view
  }

  func updateNSView(_ view: BackdropView, context: Context) {}

  final class BackdropView: NSVisualEffectView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.backgroundColor = .clear
      window?.isOpaque = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
}

struct MenuCommands: View {
  let model: Conversation
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings
  var body: some View {
    Text(model.statusText)
    Button(
      model.phase == .paused
        ? tr("Resume", "Fortsetzen") : tr("Start translation", "Übersetzung starten")
    ) { model.start() }.disabled(!model.canStart)
    Button(tr("Pause translation", "Übersetzung pausieren")) { model.pause() }.disabled(!model.busy)
    Button(tr("Stop and clear", "Stoppen und löschen")) { model.stop() }.disabled(
      model.phase == .idle)
    Divider()
    Button(
      model.overlayVisible
        ? tr("Hide subtitles", "Untertitel ausblenden")
        : tr("Show subtitles", "Untertitel einblenden")
    ) { model.toggleOverlay() }
    Button(tr("Unlock and center subtitles", "Untertitel entsperren und zentrieren")) {
      model.unlock()
    }
    if !model.options.recent.isEmpty {
      Menu(tr("Recent language pairs", "Letzte Sprachpaare")) {
        ForEach(model.options.recent, id: \.self) { pair in
          Button(pair.from.title + " → " + pair.to.title) {
            model.options[model.options.remote ? .remote : .local] = pair
          }
        }
      }.disabled(model.busy)
    }
    Divider()
    Button(tr("Open Interlingo", "Interlingo öffnen")) {
      NSApp.activate()
      openWindow(id: mainWindowID)
    }
    Button(tr("Settings…", "Einstellungen …")) {
      NSApp.activate()
      openSettings()
    }
    Button(tr("Quit Interlingo", "Interlingo beenden")) { NSApp.terminate(nil) }
  }
}
