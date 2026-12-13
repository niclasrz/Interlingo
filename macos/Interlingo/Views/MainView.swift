import SwiftUI

struct Direction: View {
  @Binding var pair: Pair
  var body: some View {
    HStack(spacing: 6) {
      picker(true)
      Button {
        pair = pair.reversed
      } label: {
        Image(systemName: "arrow.left.arrow.right")
      }
      .buttonStyle(.borderless)
      .help(tr("Swap languages", "Sprachen tauschen"))
      .accessibilityLabel(tr("Swap languages", "Sprachen tauschen"))
      picker(false)
    }
  }
  func picker(_ source: Bool) -> some View {
    let label = source ? tr("From", "Von") : tr("To", "Nach")
    return Picker(
      label,
      selection: Binding(
        get: { source ? pair.from : pair.to },
        set: { lang in
          if lang == (source ? pair.to : pair.from) {
            pair = pair.reversed
          } else if source {
            pair.from = lang
          } else {
            pair.to = lang
          }
        })
    ) {
      ForEach(Language.allCases) { Text($0.title).tag($0) }
    }.labelsHidden().frame(width: 110).accessibilityLabel(label)
  }
}
struct AudioRow: View {
  @Bindable var model: Conversation
  let lane: Lane
  private var defaultTitle: String {
    lane == .remote
      ? tr("All system audio", "Gesamtes Systemaudio")
      : tr("Default microphone", "Standardmikrofon")
  }
  var body: some View {
    let remote = lane == .remote
    let selected = remote ? $model.options.bundle : $model.options.input
    let choices = remote ? model.apps : model.inputs
    HStack(spacing: 12) {
      Image(systemName: lane.symbol).frame(width: 18).foregroundStyle(.secondary)
        .accessibilityLabel(lane.label)
      Group {
        if model.busy {
          Text(
            choices.first { $0.id == selected.wrappedValue }?.title
              ?? (selected.wrappedValue.isEmpty ? defaultTitle : selected.wrappedValue)
          )
          .lineLimit(1).truncationMode(.middle)
        } else {
          Picker(lane.label, selection: selected) {
            Text(defaultTitle).tag("")
            if !selected.wrappedValue.isEmpty
              && !choices.contains(where: { $0.id == selected.wrappedValue })
            {
              Text(selected.wrappedValue + " · " + tr("Offline", "Offline")).tag(
                selected.wrappedValue)
            }
            Divider()
            ForEach(choices) { Text($0.title).tag($0.id) }
          }.labelsHidden().accessibilityLabel(lane.label)
        }
      }.frame(minWidth: 158, idealWidth: 204, maxWidth: 236, alignment: .leading)
      let level = Double(model.status[lane]?.meter?.peakLevel ?? 0)
      ProgressView(value: min(1, sqrt(level) * 2.4)).frame(width: 46)
        .accessibilityLabel(tr("Input level", "Eingangspegel"))
      Spacer(minLength: 4)
      if model.busy {
        Text(model.options[lane].from.title).frame(width: 90, alignment: .trailing)
        Image(systemName: "arrow.right").foregroundStyle(.secondary)
        Text(model.options[lane].to.title).frame(width: 90, alignment: .leading)
      } else {
        Direction(pair: $model.options[lane])
      }
    }.controlSize(.regular)
  }
}
struct ModePicker: View {
  @Bindable var model: Conversation
  var body: some View {
    Picker(
      tr("Sources", "Quellen"),
      selection: Binding(
        get: { model.options.remote ? (model.options.local ? 2 : 0) : 1 },
        set: {
          model.options.remote = $0 != 1
          model.options.local = $0 != 0
        }
      )
    ) {
      Text(Lane.remote.label).tag(0)
      Text(Lane.local.label).tag(1)
      Text(tr("Both", "Beide")).tag(2)
    }.pickerStyle(.segmented).labelsHidden().fixedSize()
  }
}
struct MainView: View {
  @Bindable var model: Conversation
  @State private var showReplies = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.openSettings) private var openSettings
  var body: some View {
    VStack(spacing: 16) {
      Sources(model: model)
      if let message = model.problem {
        HStack {
          Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
          Text(message).fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button(tr("Settings", "Einstellungen")) { openSettings() }
          Button {
            model.problem = nil
          } label: {
            Image(systemName: "xmark")
          }.buttonStyle(.plain).accessibilityLabel(tr("Dismiss", "Schliessen"))
        }.padding(.horizontal, 14)
      }
      GeometryReader { space in
        HStack(spacing: 14) {
          Transcript(model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
              RoundedRectangle(cornerRadius: 22)
                .strokeBorder(contrast == .increased ? .secondary : .quaternary)
                .allowsHitTesting(false)
            }
          if showReplies {
            ReplyPane(model: model)
              .frame(width: min(396, max(284, space.size.width * 0.34)))
              .transition(.move(edge: .trailing).combined(with: .opacity))
          }
        }.clipped()
      }
      Controls(model: model)
    }
    .padding(.horizontal, 20).padding(.bottom, 18).padding(.top, 8)
    .frame(minWidth: 700, maxWidth: 2400, minHeight: 520, maxHeight: 1800)
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        Button {
          model.toggleOverlay()
        } label: {
          Label(
            model.overlayVisible
              ? tr("Hide subtitles", "Untertitel ausblenden")
              : tr("Float subtitles", "Untertitel einblenden"),
            systemImage: model.overlayVisible ? "pip.exit" : "pip.enter")
        }.keyboardShortcut("l", modifiers: [.command, .shift])
        Button {
          openSettings()
        } label: {
          Label(tr("Settings", "Einstellungen"), systemImage: "gearshape")
        }
      }
      ToolbarSpacer(.fixed, placement: .primaryAction)
      ToolbarItem(placement: .primaryAction) {
        Toggle(isOn: $showReplies.animation(reduceMotion ? nil : .snappy(duration: 0.24))) {
          Label(tr("Conversation", "Gespräch"), systemImage: "bubble.left.and.bubble.right")
            .labelStyle(.titleAndIcon)
        }
        .toggleStyle(.button).tint(.blue)
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .help(tr("Show or hide Mandarin replies", "Mandarin-Antworten ein- oder ausblenden"))
      }
    }
    .task {
      await model.refreshDevices()
      for await _ in NotificationCenter.default.notifications(
        named: NSApplication.didBecomeActiveNotification
      ).map({ _ in true }) {
        if !model.busy { await model.refreshDevices() }
      }
    }
  }
}
private struct Sources: View {
  let model: Conversation
  var body: some View {
    VStack(spacing: 14) {
      HStack(spacing: 10) {
        ModePicker(model: model).tint(.blue).disabled(model.busy)
        Button {
          Task { await model.refreshDevices() }
        } label: {
          Image(systemName: "arrow.clockwise")
            .frame(width: 20, height: 20)
            .glassEffect(.regular.interactive(!model.busy), in: .circle)
        }
        .buttonStyle(.borderless).help(tr("Refresh sources", "Quellen aktualisieren"))
        .accessibilityLabel(tr("Refresh sources", "Quellen aktualisieren"))
        .disabled(model.busy)
        Spacer()
        HStack(spacing: 7) {
          Circle().fill(model.capturing ? Color.green : Color.secondary.opacity(0.55))
            .frame(width: 8, height: 8)
          Text(model.statusText).font(.callout.weight(.medium))
        }.foregroundStyle(.secondary)
      }
      ForEach(Lane.allCases) { lane in
        if model.options.enabled(lane) { AudioRow(model: model, lane: lane) }
      }
    }
    .padding(.horizontal, 20).padding(.vertical, 16)
    .glassEffect(.regular, in: .rect(cornerRadius: 22))
  }
}

private struct Controls: View {
  let model: Conversation
  var body: some View {
    VStack(spacing: 8) {
      if model.status.values.contains(where: {
        $0.fallback || ($0.meter?.samples.dropped ?? 0) > 0 || ($0.meter?.samples.skipped ?? 0) > 0
      }) {
        Text(
          tr(
            "Some audio or translations needed recovery. See Diagnostics.",
            "Einige Daten mussten wiederhergestellt werden. Siehe Diagnose.")
        )
        .font(.caption).foregroundStyle(.orange)
      }
      GlassEffectContainer(spacing: 8) {
        HStack(spacing: 12) {
          Button {
            model.toggle()
          } label: {
            Label(
              model.busy
                ? tr("Pause", "Pause")
                : (model.phase == .paused ? tr("Resume", "Fortsetzen") : tr("Start", "Starten")),
              systemImage: model.busy ? "pause.fill" : "play.fill"
            )
            .frame(minWidth: 92)
          }.buttonStyle(.glassProminent).tint(.blue)
            .keyboardShortcut(.return, modifiers: .command).disabled(!model.busy && !model.canStart)
          Button {
            model.stop()
          } label: {
            Label(tr("Stop", "Stopp"), systemImage: "stop.fill")
          }.buttonStyle(.glass).disabled(model.phase == .idle)
          Spacer()
          Button {
            model.clear()
          } label: {
            Label(tr("Clear", "Leeren"), systemImage: "trash")
          }
          .disabled(model.lines.isEmpty && !model.busy).buttonStyle(.glass)
          .help(tr("Clear text and reset context", "Text und Kontext löschen"))
        }.controlSize(.large)
      }
    }
  }
}

struct Transcript: View {
  let model: Conversation
  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 24) {
          ForEach(model.lines) { line in
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 7) {
                Label(line.lane.label, systemImage: line.lane.symbol)
                  .foregroundStyle(line.lane == .remote ? Color.accentColor : Color.teal)
                  .fontWeight(.semibold)
                Text(line.date, format: .dateTime.hour().minute().second()).monospacedDigit()
              }.foregroundStyle(.secondary).font(.caption)
              Text(line.text).font(.system(size: 22, weight: .medium)).foregroundStyle(
                line.final ? .primary : .secondary)
              if model.options.original {
                Text(line.source).font(.body).foregroundStyle(.secondary)
              }
              if model.options.pinyin, let s = line.pinyin { Text(s).foregroundStyle(.secondary) }
            }.textSelection(.enabled)
          }
          if model.options.original {
            ForEach(Lane.allCases) { lane in
              if let s = model.status[lane]?.partial, !s.isEmpty {
                Text(s).foregroundStyle(.secondary).italic()
              }
            }
          }
          Color.clear.frame(height: 1).id("tail")
        }.frame(maxWidth: 860, alignment: .leading).padding(20)
      }
      .scrollContentBackground(.hidden)
      .onChange(of: model.revision) { proxy.scrollTo("tail", anchor: .bottom) }
      .overlay {
        if model.lines.isEmpty && !model.status.values.contains(where: { !$0.partial.isEmpty }) {
          VStack(spacing: 10) {
            Image(systemName: model.busy ? "waveform" : "captions.bubble.fill")
              .font(.system(size: 46, weight: .medium))
              .foregroundStyle(
                .linearGradient(
                  colors: [.cyan, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
              )
              .padding(.bottom, 6)
            Text(
              model.busy
                ? tr("Waiting for speech", "Warte auf Sprache")
                : tr("Live translation", "Live-Übersetzung")
            ).font(.title.weight(.semibold))
            Text(
              model.busy
                ? tr(
                  "Subtitles will appear here as people speak.",
                  "Untertitel erscheinen hier, sobald jemand spricht.")
                : tr(
                  "Choose a source and press Start. Audio stays on this Mac.",
                  "Wähle eine Quelle und drücke Starten. Audio bleibt auf diesem Mac.")
            )
            .foregroundStyle(.secondary)
            Text(
              tr(
                "Get everyone’s permission before capturing speech.",
                "Hole vor der Aufnahme die Zustimmung aller Beteiligten ein.")
            ).font(.caption).foregroundStyle(.secondary)
          }.multilineTextAlignment(.center).padding(.horizontal, 16)
        }
      }
    }
  }
}
