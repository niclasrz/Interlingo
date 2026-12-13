import SwiftUI

extension Reply {
  @MainActor func copy(_ format: ReplyFormat, to board: NSPasteboard) -> Bool {
    board.clearContents()
    return board.setString(text(format), forType: .string)
  }
}

struct ReplyPane: View {
  let model: Conversation
  @Environment(\.colorSchemeContrast) private var contrast
  @AppStorage("ReplyFormat") private var format = ReplyFormat.both
  @AppStorage("ReplyMeaning") private var meaning = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(tr("Suggested replies", "Antwortvorschläge")).font(.headline)
        Spacer()
        Toggle(tr("English", "Englisch"), isOn: $meaning)
          .toggleStyle(.checkbox).font(.callout)
          .tint(.blue)
          .help(tr("Show English meaning", "Englische Bedeutung anzeigen"))
      }
      Picker(tr("Reply format", "Antwortformat"), selection: $format) {
        Text("汉字").tag(ReplyFormat.characters)
        Text("Pinyin").tag(ReplyFormat.pinyin)
        Text(tr("Both", "Beides")).tag(ReplyFormat.both)
      }.pickerStyle(.segmented).labelsHidden().tint(.blue)
      if let turn = ReplyRequest(lines: model.lines, options: model.options) {
        ReplyList(turn: turn, format: format, meaning: meaning).id(turn)
      } else {
        VStack(spacing: 10) {
          Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 26))
            .foregroundStyle(.tint)
          Text(tr("Mandarin replies", "Antworten auf Mandarin")).font(.headline)
          Text(
            model.options.remote && model.options.local
              ? tr(
                "Replies follow desktop speech. Your microphone won’t change them.",
                "Antworten folgen dem Computerton. Dein Mikrofon ändert sie nicht.")
              : tr(
                "Suggestions appear after the first complete translation.",
                "Vorschläge erscheinen nach der ersten vollständigen Übersetzung.")
          )
          .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(18)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(.ultraThinMaterial, in: .rect(cornerRadius: 22))
    .overlay {
      RoundedRectangle(cornerRadius: 22)
        .strokeBorder(contrast == .increased ? .secondary : .quaternary)
        .allowsHitTesting(false)
    }
  }
}

private struct ReplyList: View {
  let turn: ReplyRequest
  let format: ReplyFormat
  let meaning: Bool
  @State private var suggestions = [Reply]()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Label {
          Text(turn.translation).lineLimit(2).help(turn.translation)
        } icon: {
          Image(systemName: "arrowshape.turn.up.left")
        }.font(.callout).foregroundStyle(.secondary)
          .padding(.bottom, 12)
        if suggestions.isEmpty {
          ProgressView(tr("Thinking…", "Überlege …")).controlSize(.small)
            .frame(maxWidth: .infinity).padding()
            .task(priority: .utility) {
              guard let result = try? await ReplyGenerator.suggestions(for: turn), !Task.isCancelled
              else {
                return
              }
              if suggestions.isEmpty { suggestions = result }
            }
            // Keep the first usable set stable even if a cold model takes too long.
            .task(priority: .utility) {
              try? await Task.sleep(for: .seconds(6))
              if !Task.isCancelled, suggestions.isEmpty {
                suggestions = ReplyGenerator.clarifications
              }
            }
        }
        ForEach(suggestions, id: \.characters) { reply in
          Divider()
          ReplyRow(reply: reply, format: format, meaning: meaning)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollContentBackground(.hidden)

  }
}

private struct ReplyRow: View {
  let reply: Reply
  let format: ReplyFormat
  let meaning: Bool
  @State private var copied: String?

  var body: some View {
    let text = reply.text(format)
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 6) {
        if format != .pinyin {
          Text(reply.characters).font(.system(size: 19, weight: .medium))
        }
        if format != .characters {
          Text(reply.pinyin).font(.system(size: format == .both ? 15 : 17))
            .foregroundStyle(format == .both ? .secondary : .primary)
        }
        if meaning {
          Text(reply.meaning).font(.callout).foregroundStyle(.secondary).italic()
        }
      }
      .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        if reply.copy(format, to: .general) { copied = text }
      } label: {
        Image(systemName: copied == text ? "checkmark" : "doc.on.doc")
          .frame(width: 24, height: 24).contentShape(Rectangle())
          .glassEffect(.regular.interactive(), in: .circle)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(tr("Copy reply", "Antwort kopieren"))
      .accessibilityValue(text)
      .help(copied == text ? tr("Copied", "Kopiert") : tr("Copy reply", "Antwort kopieren"))
      .task(id: copied) {
        guard copied != nil else { return }
        try? await Task.sleep(for: .seconds(1.4))
        if !Task.isCancelled { copied = nil }
      }
    }.padding(.vertical, 15)
  }
}
