import AVFoundation
import ScreenCaptureKit
import Synchronization

// ScreenCaptureKit alternate path. Register audio output only. No screen
// samples are delivered to Interlingo, rendered or stored.
private final class AudioOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
  let engine: Engine
  let failed = Mutex(false)
  init(_ engine: Engine) { self.engine = engine }
  func stream(_ stream: SCStream, didStopWithError error: Error) { failed.withLock { $0 = true } }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .audio, sampleBuffer.isValid, let description = sampleBuffer.formatDescription,
      let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
      format.mBitsPerChannel == 32, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
      format.mSampleRate >= 8000, format.mSampleRate <= 192000
    else { return }
    var buffers = AudioBufferList()
    var block: CMBlockBuffer?
    let result = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: &buffers,
      bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block)
    guard result == noErr, buffers.mNumberBuffers == 1, let raw = buffers.mBuffers.mData,
      buffers.mBuffers.mNumberChannels == 1
    else { return }
    let pts = sampleBuffer.presentationTimeStamp
    let host = pts.isNumeric && pts.seconds > 0 ? CMClockConvertHostTimeToSystemUnits(pts) : 0
    withExtendedLifetime(block) {
      _ = engine.push(
        raw.assumingMemoryBound(to: Float.self), frames: buffers.mBuffers.mDataByteSize / 4,
        channels: 1, rate: UInt32(format.mSampleRate), hostTime: host)
    }
  }
}

enum ScreenAudio {
  static func run(_ engine: Engine, bundle: String, active: @Sendable () async -> Void) async throws
  {
    let content: SCShareableContent
    do {
      content = try await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: false)
    } catch { throw Fault.screenPermission }
    guard let display = content.displays.first else { throw Fault.device }
    let filter: SCContentFilter
    if bundle.isEmpty {
      filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
    } else {
      let apps = content.applications.filter { Hardware.matches($0.bundleIdentifier, bundle) }
      guard !apps.isEmpty else { throw Fault.device }
      filter = SCContentFilter(display: display, including: apps, exceptingWindows: [])
    }
    let config = SCStreamConfiguration()
    config.capturesAudio = true
    config.excludesCurrentProcessAudio = bundle.isEmpty
    config.captureMicrophone = false
    config.sampleRate = 48000
    config.channelCount = 1
    config.width = 2
    config.height = 2
    config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
    let output = AudioOutput(engine)
    let stream = SCStream(filter: filter, configuration: config, delegate: output)
    try stream.addStreamOutput(
      output, type: .audio,
      sampleHandlerQueue: DispatchQueue(
        label: "net.sortexnetwork.interlingo.audio", qos: .userInitiated))
    try Task.checkCancellation()
    try await stream.startCapture()
    do {
      try Task.checkCancellation()
      await active()
      var last: UInt64 = 0
      var missing = 0
      var targets = bundle.isEmpty ? [] : Hardware.targets(bundle).0
      while !Task.isCancelled {
        try await Task.sleep(for: .seconds(1))
        if output.failed.withLock({ $0 }) { throw Fault.device }
        if !bundle.isEmpty {
          let ids = Hardware.targets(bundle).0
          if ids != targets {
            let available = try await SCShareableContent.current
            let apps = available.applications.filter {
              Hardware.matches($0.bundleIdentifier, bundle)
            }
            guard !apps.isEmpty else { throw Fault.device }
            try await stream.updateContentFilter(
              SCContentFilter(display: display, including: apps, exceptingWindows: []))
            targets = ids
          }
        }
        let count = engine.stats().callbacks
        missing = count == last ? missing + 1 : 0
        if missing >= 6 { throw Fault.unavailable }
        last = count
      }
    } catch {
      try? await stream.stopCapture()
      throw error
    }
    try await stream.stopCapture()
  }
}
