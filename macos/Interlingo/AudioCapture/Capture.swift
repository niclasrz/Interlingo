import AVFoundation
import CoreAudio
import Foundation
import Synchronization

enum Source: Hashable, Sendable {
  case screen(String)
  case desktop(String)  // empty means all output
  case microphone(String)  // empty means default input
  var input: String? {
    if case .microphone(let id) = self { return id }
    return nil
  }
  static func authorize(_ status: AVAuthorizationStatus) async -> Bool {
    switch status {
    case .authorized: return true
    case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
    default: return false
    }
  }
  func capture(_ engine: Engine, active: @Sendable () async -> Void) async throws {
    if case .screen(let bundle) = self {
      try await ScreenAudio.run(engine, bundle: bundle, active: active)
      return
    }
    if input != nil, !(await Source.authorize(AVCaptureDevice.authorizationStatus(for: .audio))) {
      throw Fault.permission
    }
    try Task.checkCancellation()
    let id = try Hardware.device(input)
    guard id != 0 else { throw Fault.device }
    let rate = try Hardware.value(id, kAudioDevicePropertyNominalSampleRate, Double.zero)
    let capture: Capture
    switch self {
    case .screen: throw Fault.unavailable
    case .desktop(let bundle): capture = try Desktop(engine, bundle: bundle)
    case .microphone(let uid):
      let systemDefault = try Hardware.device("")
      capture = try Microphone(engine, device: uid.isEmpty || id == systemDefault ? nil : id)
      if id != systemDefault {
        // HAL asynchronously stops the engine after a device switch.
        try await Task.sleep(for: .milliseconds(180))
        try (capture as? Microphone)?.restartIfNeeded()
      }
    }
    defer { capture.stop() }
    try Task.checkCancellation()
    await active()
    var previous: UInt64 = 0
    var quiet = 0
    while !Task.isCancelled {
      try await Task.sleep(for: .seconds(1))
      let count = engine.stats().callbacks
      quiet = count == previous ? quiet + 1 : 0
      previous = count
      guard try Hardware.device(input) == id,
        try Hardware.value(id, kAudioDevicePropertyNominalSampleRate, Double.zero) == rate,
        !capture.interrupted
      else { throw Fault.device }
      // A process tap can go idle indefinitely between utterances or
      // before a call connects. Only continuous mic input has a watchdog.
      if input != nil && quiet >= 5 { throw Fault.unavailable }
    }
  }
}
// Owned by a single capture task. The callback retains only the FFI wrapper
// and immutable stream format. HAL stop and teardown run before owner release.
private protocol Capture: AnyObject {
  func stop()
  var interrupted: Bool { get }
}
private final class Desktop: Capture {
  private var tap: AudioObjectID = 0, aggregate: AudioObjectID = 0
  private var proc: AudioDeviceIOProcID?
  private let bundle: String
  private let names: [String]
  var interrupted: Bool {
    !bundle.isEmpty && Hardware.targets(bundle).1.contains(where: { !names.contains($0) })
  }
  init(_ engine: Engine, bundle: String) throws {
    self.bundle = bundle
    let targets = bundle.isEmpty ? ([], []) : Hardware.targets(bundle)
    names = targets.1
    let desc = CATapDescription()
    desc.name = "Interlingo"
    desc.isPrivate = true
    desc.isMixdown = true
    desc.isMono = true
    desc.muteBehavior = .unmuted
    desc.isExclusive = bundle.isEmpty
    if !bundle.isEmpty {
      desc.processes = targets.0
      desc.bundleIDs = names
      desc.isProcessRestoreEnabled = true
    }
    do {
      try check(AudioHardwareCreateProcessTap(desc, &tap))
      let uid = Hardware.string(tap, kAudioTapPropertyUID) ?? desc.uuid.uuidString
      let asbd = try Hardware.value(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription())
      guard asbd.mFormatID == kAudioFormatLinearPCM,
        asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
        asbd.mBitsPerChannel == 32, asbd.mSampleRate >= 8000, asbd.mSampleRate <= 192000
      else { throw Fault.format }
      let rate = UInt32(asbd.mSampleRate.rounded())
      let config: [String: Any] = [
        kAudioAggregateDeviceNameKey: "Interlingo",
        kAudioAggregateDeviceUIDKey: "net.sortexnetwork.interlingo." + UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [
          [kAudioSubTapUIDKey: uid, kAudioSubTapDriftCompensationKey: true]
        ],
      ]
      try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate))
      try check(
        AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, stamp, _, _ in
          guard input.pointee.mNumberBuffers > 0 else { return }
          let b = input.pointee.mBuffers
          guard let data = b.mData, b.mNumberChannels > 0 else { return }
          engine.push(
            data.assumingMemoryBound(to: Float.self),
            frames: b.mDataByteSize / 4 / b.mNumberChannels, channels: b.mNumberChannels,
            rate: rate, hostTime: stamp.pointee.mHostTime)
        })
      try Task.checkCancellation()
      try check(AudioDeviceStart(aggregate, proc))
    } catch {
      stop()
      throw error
    }
  }
  private func check(_ error: OSStatus) throws { if error != noErr { throw Fault.tap(error) } }
  func stop() {
    if let proc {
      AudioDeviceStop(aggregate, proc)
      AudioDeviceDestroyIOProcID(aggregate, proc)
      self.proc = nil
    }
    if aggregate != 0 {
      AudioHardwareDestroyAggregateDevice(aggregate)
      aggregate = 0
    }
    if tap != 0 {
      AudioHardwareDestroyProcessTap(tap)
      tap = 0
    }
  }
  deinit { stop() }
}
private final class Microphone: Capture {
  private let audio = AVAudioEngine()
  private var installed = false
  var interrupted: Bool { !audio.isRunning }
  init(_ engine: Engine, device: AudioDeviceID?) throws {
    let input = audio.inputNode
    if let device {
      guard let unit = input.audioUnit else { throw Fault.device }
      var id = device
      let result = AudioUnitSetProperty(
        unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
        UInt32(MemoryLayout.size(ofValue: id)))
      guard result == noErr else { throw Fault.tap(result) }
    }
    let format = input.outputFormat(forBus: 0)
    guard format.commonFormat == .pcmFormatFloat32, format.sampleRate >= 8000,
      format.sampleRate <= 192000, format.channelCount > 0
    else { throw Fault.format }
    let channels = format.isInterleaved ? format.channelCount : 1
    let rate = UInt32(format.sampleRate.rounded())
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(rate / 50), format: format) {
      buffer, when in
      guard let samples = buffer.floatChannelData?[0] else { return }
      engine.push(
        samples, frames: buffer.frameLength, channels: channels, rate: rate,
        hostTime: when.isHostTimeValid ? when.hostTime : 0)
    }
    installed = true
    do { try audio.start() } catch {
      stop()
      throw error
    }
  }
  func restartIfNeeded() throws {
    if !audio.isRunning { try audio.start() }
  }
  deinit { stop() }
  func stop() {
    if installed {
      audio.inputNode.removeTap(onBus: 0)
      audio.stop()
      installed = false
    }
  }
}
