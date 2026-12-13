import SwiftUI

struct PreferencesView: View {
  @Bindable var model: Conversation
  var body: some View {
    TabView {
      Tab(tr("General", "Allgemein"), systemImage: "gearshape") { general }
      Tab(tr("Subtitles", "Untertitel"), systemImage: "captions.bubble") { appearance }
      Tab(tr("Models", "Modelle"), systemImage: "arrow.down.circle") { ModelsView(model: model) }
      Tab(tr("Diagnostics", "Diagnose"), systemImage: "waveform.path.ecg") { diagnostics }
      Tab(tr("Privacy & About", "Datenschutz & Info"), systemImage: "lock.shield") { about }
    }.frame(width: 660, height: 525)
  }
  var general: some View {
    Form {
      Section {
        Picker(
          tr("Interface language", "App-Sprache"), selection: Bindable(Interface.shared).german
        ) {
          Text("English").tag(false)
          Text("Deutsch").tag(true)
        }
        ModePicker(model: model).disabled(model.busy)
        ForEach(Lane.allCases) { lane in
          if model.options.enabled(lane) { AudioRow(model: model, lane: lane).disabled(model.busy) }
        }
      }
      Section {
        Picker(
          tr("Desktop capture", "Systemaudio"),
          selection: Binding(
            get: { model.options.screenAudio ?? false }, set: { model.options.screenAudio = $0 })
        ) {
          Text("Core Audio").tag(false)
          Text("ScreenCaptureKit").tag(true)
        }
        Picker(tr("Speech recognition", "Spracherkennung"), selection: $model.options.recognition) {
          Text(tr("Automatic", "Automatisch")).tag(Recognition.automatic)
          Text("Apple Speech").tag(Recognition.apple)
          Text("Whisper Small").tag(Recognition.whisper)
        }
        Picker(tr("Translation", "Übersetzung"), selection: $model.options.context) {
          Text(tr("Apple Translation", "Apple Übersetzen")).tag(false)
          Text(tr("Context • Apple Intelligence", "Kontext • Apple Intelligence")).tag(true)
        }
        Toggle(
          tr("Translate stable previews", "Stabile Vorschau übersetzen"),
          isOn: $model.options.previews)
        Text(
          tr(
            "Automatic uses installed Apple speech first. Context mode uses the local language model for final turns and Apple Translation for previews and recovery.",
            "Automatisch nutzt zuerst installierte Apple-Sprachmodelle. Der Kontextmodus verwendet das lokale Sprachmodell für fertige Sätze und Apple Übersetzen für Vorschauen und bei Fehlern."
          )
        ).font(.caption).foregroundStyle(.secondary)
      }.disabled(model.busy)
      Section {
        Toggle(tr("Global shortcuts", "Globale Kurzbefehle"), isOn: $model.options.shortcuts)
        Text(
          tr(
            "⌃⌥⌘T  Start or pause     ⌃⌥⌘S  Subtitles     ⌃⌥⌘U  Unlock and center",
            "⌃⌥⌘T  Start oder Pause     ⌃⌥⌘S  Untertitel     ⌃⌥⌘U  Entsperren und zentrieren")
        ).font(.callout)
      }
    }.formStyle(.grouped).task { await model.refreshDevices() }
  }
  var appearance: some View {
    Form {
      Section {
        Slider(value: $model.options.fontSize, in: 15...52, step: 1) {
          Text(tr("Text size", "Schriftgrösse") + " · \(Int(model.options.fontSize)) pt")
        }
        Slider(value: $model.options.opacity, in: 0.12...1) {
          Text(tr("Background opacity", "Deckkraft") + " · \(Int(model.options.opacity*100))%")
        }
        Stepper(
          tr("Recent lines", "Letzte Beiträge") + " · \(model.options.rows)",
          value: $model.options.rows, in: 1...5)
        Toggle(tr("Show original", "Original anzeigen"), isOn: $model.options.original)
        Toggle(tr("Pinyin with tones", "Pinyin mit Tonzeichen"), isOn: $model.options.pinyin)
        Toggle(tr("Speaker labels", "Sprecher anzeigen"), isOn: $model.options.labels)
        Toggle(tr("Timestamps", "Zeitstempel"), isOn: $model.options.times)
      }
      Section {
        Toggle(
          tr("Click through subtitles", "Klicks durch Untertitel weiterleiten"),
          isOn: $model.options.clickThrough)
        HStack {
          Button(model.overlayVisible ? tr("Hide", "Ausblenden") : tr("Show", "Einblenden")) {
            model.toggleOverlay()
          }
          Button(tr("Unlock and center", "Entsperren und zentrieren")) { model.unlock() }
        }
        Text(
          tr(
            "Drag the panel or resize its edges. You can always unlock it from the menu bar.",
            "Verschiebe das Fenster oder ziehe an den Rändern. Über die Menüleiste kannst du es jederzeit entsperren."
          )
        ).foregroundStyle(.secondary).font(.caption)
      }
    }.formStyle(.grouped)
  }
  var diagnostics: some View {
    Form {
      ForEach(Lane.allCases) { lane in
        Section(lane.label) {
          if let status = model.status[lane], let meter = status.meter {
            let s = meter.samples
            LabeledContent(tr("Queue depth", "Warteschlange"), value: "\(s.depth) / 96")
            LabeledContent(
              tr("Dropped input frames", "Verlorene Eingangsframes"), value: "\(s.dropped)")
            LabeledContent(tr("Skipped translations", "Übersprungen"), value: "\(s.skipped)")
            LabeledContent(
              tr("Audio ingress, mean / peak", "Audioeingang, Mittel / Spitze"),
              value: "\(s.total_ns/max(1,s.callbacks)) / \(s.peak_ns) ns")
            LabeledContent(
              tr("Last input delay", "Letzte Eingangsverzögerung"),
              value: "\(s.lag_ns/1_000_000) ms")
            if let cost = status.lastTranslation {
              LabeledContent(
                tr("Last translation", "Letzte Übersetzung"), value: "\(Int(cost*1000)) ms")
            }
            if status.fallback {
              Text(
                tr(
                  "Context unavailable. Using Apple Translation.",
                  "Kontext nicht verfügbar. Apple Übersetzen wird verwendet."))
            }
          } else {
            Text(tr("Inactive", "Inaktiv")).foregroundStyle(.secondary)
          }
        }
      }
    }.formStyle(.grouped)
  }
  var about: some View {
    Form {
      Section("Interlingo 0.2.0 · SortexNetwork") {
        Text(
          tr(
            "Get permission from everyone before capturing speech. Desktop audio can include notifications and other participants. Use headphones to reduce microphone echo.",
            "Hole vor der Aufnahme die Zustimmung aller Beteiligten ein. Systemaudio kann Benachrichtigungen und andere Personen enthalten. Verwende Kopfhörer gegen Echos."
          ))
        Text(
          tr(
            "Recognition and translation run on this Mac. No analytics, recordings or saved conversation history. Stop or Clear discards the session. Downloads require a connection.",
            "Erkennung und Übersetzung laufen auf diesem Mac. Keine Analyse, Aufnahmen oder gespeicherten Gespräche. Stopp oder Leeren verwirft die Sitzung. Downloads benötigen eine Verbindung."
          ))
        Text(
          tr(
            "Enable Microphone or System Audio Recording in System Settings → Privacy & Security when requested.",
            "Erlaube bei Aufforderung Mikrofon oder Systemaudioaufnahme unter Systemeinstellungen → Datenschutz & Sicherheit."
          ))
        Button(tr("Open System Settings", "Systemeinstellungen öffnen")) {
          if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy")
          {
            NSWorkspace.shared.open(url)
          }
        }
        if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt") {
          Button(tr("Licenses", "Lizenzen")) { NSWorkspace.shared.open(url) }
        }
      }
    }.formStyle(.grouped)
  }
}
