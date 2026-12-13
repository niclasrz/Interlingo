import AppKit
import CoreAudio
import Foundation

struct AudioChoice: Hashable, Identifiable, Sendable {
  let id: String
  let title: String
}
enum Hardware {
  static let system = AudioObjectID(kAudioObjectSystemObject)
  static func property(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ seed: T)
    throws -> T
  {
    var key = property(selector)
    var out = seed
    var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &out) {
      AudioObjectGetPropertyData(id, &key, 0, nil, &size, $0)
    }
    guard status == noErr else { throw Fault.tap(status) }
    return out
  }
  static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    let result = try? value(id, selector, Optional<Unmanaged<CFString>>.none)
    return result?.takeRetainedValue() as String?
  }
  static func list(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var key = property(selector)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &key, 0, nil, &size) == noErr, size > 0 else {
      return []
    }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    let status = ids.withUnsafeMutableBytes {
      AudioObjectGetPropertyData(system, &key, 0, nil, &size, $0.baseAddress!)
    }
    return status == noErr ? Array(ids.prefix(Int(size) / 4)) : []
  }
  static func inputs() -> [(device: AudioDeviceID, choice: AudioChoice)] {
    list(kAudioHardwarePropertyDevices).compactMap { id in
      var address = property(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
      var size: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0,
        let uid = string(id, kAudioDevicePropertyDeviceUID),
        !uid.hasPrefix("net.sortexnetwork.interlingo."),
        let name = string(id, kAudioObjectPropertyName)
      else { return nil }
      return (id, AudioChoice(id: uid, title: name))
    }
  }
  static func device(_ uid: String?) throws -> AudioDeviceID {
    guard let uid else {
      return try value(system, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0))
    }
    if uid.isEmpty { return try value(system, kAudioHardwarePropertyDefaultInputDevice, UInt32(0)) }
    guard let id = inputs().first(where: { $0.choice.id == uid })?.device else {
      throw Fault.device
    }
    return id
  }
  // Core Audio helpers may not exist yet when a call starts. The bundle
  // identifiers below were checked against the installed applications.
  static func helperIDs(_ bundle: String) -> Set<String> {
    switch bundle {
    case "com.google.Chrome": ["com.google.Chrome.helper"]
    case "com.tencent.xinWeChat":
      [
        "com.tencent.xinWeChat.WeChatHelper", "com.tencent.xinWeChat.xplayer",
        "com.tencent.flue.WeChatAppEx",
      ]
    default: []
    }
  }
  static func matches(_ name: String, _ bundle: String) -> Bool {
    name == bundle || name.hasPrefix(bundle + ".") || helperIDs(bundle).contains(name)
  }
  static func targets(_ bundle: String) -> ([AudioObjectID], [String]) {
    var ids = [AudioObjectID]()
    var names = helperIDs(bundle).union([bundle])
    for id in list(kAudioHardwarePropertyProcessObjectList) {
      guard let name = string(id, kAudioProcessPropertyBundleID), matches(name, bundle) else {
        continue
      }
      ids.append(id)
      names.insert(name)
    }
    return (ids.sorted(), names.sorted())
  }
  @MainActor static func apps() -> [AudioChoice] {
    var known = Set<String>()
    return NSWorkspace.shared.runningApplications.compactMap { app in
      guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
        id != Bundle.main.bundleIdentifier,
        let name = app.localizedName, known.insert(id).inserted
      else { return nil }
      return AudioChoice(id: id, title: name)
    }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
  }
}
