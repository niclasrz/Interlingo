import Foundation
// swift-tools-version: 6.2
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let native = root + "/.local/native/"
let archives = [
  "src/libwhisper.a", "ggml/src/libggml.a", "ggml/src/libggml-cpu.a",
  "ggml/src/ggml-metal/libggml-metal.a", "ggml/src/ggml-blas/libggml-blas.a",
  "ggml/src/libggml-base.a",
]
let package = Package(
  name: "Interlingo", platforms: [.macOS(.v26)],
  targets: [
    .systemLibrary(name: "CInterlingo", path: "macos/CInterlingo/include"),
    .executableTarget(
      name: "Interlingo", dependencies: ["CInterlingo"], path: "macos/Interlingo",
      exclude: ["Resources"],
      linkerSettings: [
        .unsafeFlags(
          ["-L" + root + "/.local", "-L" + root + "/target/release", "-lbridge", "-linterlingo"]
            + archives.map { native + $0 }),
        .linkedLibrary("c++"), .linkedFramework("Metal"), .linkedFramework("MetalKit"),
        .linkedFramework("Accelerate"),
      ]),
    .testTarget(
      name: "InterlingoTests", dependencies: ["Interlingo"], path: "macos/InterlingoTests"),
  ], swiftLanguageModes: [.v6])
