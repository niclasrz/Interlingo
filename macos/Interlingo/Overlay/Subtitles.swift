import AppKit
import SwiftUI

@MainActor final class Subtitles {
  private(set) var panel: NSPanel?
  var interactive = true { didSet { panel?.ignoresMouseEvents = !interactive } }
  func show(_ model: Conversation) {
    let p =
      panel
      ?? NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 680, height: 190),
        styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
    if panel == nil {
      p.isOpaque = false
      p.backgroundColor = .clear
      p.hasShadow = false
      p.isFloatingPanel = true
      p.level = .floating
      p.isMovableByWindowBackground = true
      p.hidesOnDeactivate = false
      p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      p.minSize = NSSize(width: 280, height: 86)
      p.isReleasedWhenClosed = false
      panel = p
      if !p.setFrameUsingName("SubtitleFrameV2")
        || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(p.frame) })
      {
        recenter()
      }
      p.setFrameAutosaveName("SubtitleFrameV2")
    }
    let frame = p.frame
    let view = PanelContent(rootView: SubtitleStrip(model: model))
    view.sizingOptions = []
    view.frame = NSRect(origin: .zero, size: frame.size)
    p.contentView = view
    p.setFrame(frame, display: true)
    interactive = !model.options.clickThrough
    p.orderFrontRegardless()
  }
  func recenter() {
    guard let p = panel,
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    else { return }
    let bounds = screen.visibleFrame
    let size = NSSize(width: min(bounds.width - 40, 680), height: min(bounds.height - 40, 190))
    p.setFrame(
      .init(
        x: bounds.midX - size.width / 2, y: bounds.minY + 40, width: size.width, height: size.height
      ), display: true)
  }
  func hide() {
    panel?.orderOut(nil)
    panel?.contentView = nil
  }
}
private final class PanelContent: NSHostingView<SubtitleStrip> {
  override var mouseDownCanMoveWindow: Bool { true }
  override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}
private struct SubtitleStrip: View {
  let model: Conversation
  var body: some View {
    let o = model.options
    VStack(alignment: .center, spacing: 10) {
      if model.lines.isEmpty {
        Text(model.statusText).font(.system(size: o.fontSize, weight: .medium)).foregroundStyle(
          .white.opacity(0.76))
      } else {
        ForEach(model.lines.suffix(o.rows)) { line in
          VStack(spacing: 3) {
            if o.labels || o.times {
              HStack {
                if o.labels { Text(line.lane.label) }
                if o.times { Text(line.date, format: .dateTime.hour().minute().second()) }
              }.font(.caption).foregroundStyle(.white.opacity(0.75))
            }
            Text(line.text).font(.system(size: o.fontSize, weight: .medium)).foregroundStyle(
              .white.opacity(line.final ? 1 : 0.76))
            if o.original {
              Text(line.source).font(.system(size: o.fontSize * 0.73)).foregroundStyle(
                .white.opacity(0.85))
            }
            if o.pinyin, let pinyin = line.pinyin {
              Text(pinyin).font(.system(size: o.fontSize * 0.67)).foregroundStyle(
                .white.opacity(0.8))
            }
          }.fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .multilineTextAlignment(.center)
    .padding(16).frame(
      maxWidth: .infinity, maxHeight: .infinity,
      alignment: model.lines.count < 2 ? .center : .bottom
    )
    .background(
      .black.opacity(o.opacity), in: RoundedRectangle(cornerRadius: 18, style: .continuous)
    )
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .accessibilityLabel(tr("Floating subtitles", "Schwebende Untertitel"))
  }
}
