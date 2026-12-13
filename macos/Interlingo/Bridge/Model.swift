import CryptoKit
import Foundation

struct Manifest: Codable, Sendable {
  let version: Int
  let name, file, sha256, license: String
  let url: URL
  let bytes: Int64
  let languages: [String]
  static func read(_ url: URL? = Bundle.main.url(forResource: "small", withExtension: "json"))
    throws -> Manifest
  {
    guard let url else { throw Fault.speech("Whisper") }
    let m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    guard m.version == 1, m.file == "ggml-small-q5_1.bin", m.url.scheme == "https",
      m.url.host == "huggingface.co", m.sha256.count == 64, m.bytes > 0
    else { throw Fault.format }
    return m
  }
  var location: URL {
    URL.applicationSupportDirectory.appending(
      path: "Interlingo/Models", directoryHint: .isDirectory
    ).appending(path: file)
  }
  func verify(_ local: URL) throws {
    let handle = try FileHandle(forReadingFrom: local)
    defer { try? handle.close() }
    var digest = SHA256()
    guard try handle.seekToEnd() == UInt64(bytes) else { throw Fault.format }
    try handle.seek(toOffset: 0)
    while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
      try Task.checkCancellation()
      digest.update(data: data)
    }
    let hex = digest.finalize().map { String(format: "%02x", $0) }.joined()
    guard hex == sha256 else { throw Fault.format }
  }
  func install(_ progress: @escaping @Sendable (Double) async -> Void) async throws {
    let fm = FileManager.default
    let directory = location.deletingLastPathComponent()
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    if fm.fileExists(atPath: location.path), (try? verify(location)) != nil { return }
    let disk = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    guard (disk.volumeAvailableCapacityForImportantUsage ?? 0) > bytes + 256_000_000 else {
      throw CocoaError(.fileWriteOutOfSpace)
    }
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (temp, response) = try await session.download(
      from: url, delegate: Transfer(progress: progress))
    defer { try? fm.removeItem(at: temp) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url?.scheme == "https"
    else { throw URLError(.badServerResponse) }
    try verify(temp)
    try Task.checkCancellation()
    if fm.fileExists(atPath: location.path) {
      _ = try fm.replaceItemAt(location, withItemAt: temp)
    } else {
      try fm.moveItem(at: temp, to: location)
    }
  }
}

private final class Transfer: NSObject, URLSessionDownloadDelegate {
  let progress: @Sendable (Double) async -> Void
  init(progress: @escaping @Sendable (Double) async -> Void) { self.progress = progress }
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {}
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    guard totalBytesExpectedToWrite > 0 else { return }
    let step = max(1, totalBytesExpectedToWrite / 100)
    if (totalBytesWritten - bytesWritten) / step != totalBytesWritten / step {
      let ratio = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
      Task { await progress(ratio) }
    }
  }
}
