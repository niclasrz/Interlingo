import AppKit
import Carbon.HIToolbox

@MainActor final class HotKeys {
  private var refs = [EventHotKeyRef]()
  private var handler: EventHandlerRef?
  private var action: ((Shortcut) -> Void)?
  func enable(_ callback: @escaping (Shortcut) -> Void) -> Bool {
    disable()
    action = callback
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let rc = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, user in
        guard let event, let user else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == 0x494c_4e47, Int(id.id) < Shortcut.allCases.count
        else { return OSStatus(eventNotHandledErr) }
        // Application event handlers run on the main event loop and are
        // removed before the controller is released.
        let key = Shortcut.allCases[Int(id.id)]
        let owner = Unmanaged<HotKeys>.fromOpaque(user).takeUnretainedValue()
        MainActor.assumeIsolated { owner.action?(key) }
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard rc == noErr else { return false }
    for (index, key) in [kVK_ANSI_T, kVK_ANSI_S, kVK_ANSI_U].enumerated() {
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        UInt32(key), UInt32(cmdKey | optionKey | controlKey),
        EventHotKeyID(signature: 0x494c_4e47, id: UInt32(index)), GetApplicationEventTarget(), 0,
        &ref)
      guard status == noErr, let ref else {
        disable()
        return false
      }
      refs.append(ref)
    }
    return true
  }
  func disable() {
    for ref in refs { UnregisterEventHotKey(ref) }
    refs.removeAll()
    if let handler {
      RemoveEventHandler(handler)
      self.handler = nil
    }
    action = nil
  }
  isolated deinit { disable() }
}
