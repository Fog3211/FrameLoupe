// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "FrameLoupe",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "FrameLoupe", path: "Sources/FrameLoupe"),
    .testTarget(name: "FrameLoupeTests", dependencies: ["FrameLoupe"])
  ]
)
