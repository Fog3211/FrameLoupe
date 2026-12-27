import AppKit
import AVFoundation
import ImageIO
import XCTest
@testable import FrameLoupe

final class FrameSheetTests: XCTestCase {
  private let size = CGSize(width: 32, height: 32)
  private let times = (0..<10).map { CMTime(value: Int64($0), timescale: 10) }

  private func temporaryURL(_ suffix: String) -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + suffix)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  func testPNGContainsOnlySelectedFramesInOrder() async throws {
    let movie = temporaryURL(".mov")
    let output = temporaryURL(".png")
    let levels: [UInt8] = [0, 255, 255, 255, 0, 0, 255, 0, 0, 255]
    try await writeTestMovie(to: movie, times: times, end: CMTime(value: 1, timescale: 1), grayLevels: levels)
    let frames = [1, 2, 4, 5, 6, 7, 9]
    let sheet = try FrameSheet(frames: frames, frameTimes: times, videoSize: size)
    try await sheet.export(asset: AVURLAsset(url: movie), to: output) { _ in }

    let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
    XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertEqual(image.width, sheet.width)
    XCTAssertEqual(image.height, sheet.height)
    // 从 PNG 的每格中央读取一个像素，验证跳帧和跨行顺序。
    for (index, frame) in frames.enumerated() {
      let rect = sheet.imageRect(at: index)
      let sample = CGRect(x: floor(rect.midX), y: floor(rect.midY), width: 1, height: 1)
      let pixel = try XCTUnwrap(image.cropping(to: sample))
      let color = try XCTUnwrap(NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
      XCTAssertEqual(color.redComponent, CGFloat(levels[frame]) / 255, accuracy: 0.1, "第 \(index) 格应为帧 #\(frame)")
    }
  }

  func testCancellationLeavesExistingDestinationUntouched() async throws {
    let movie = temporaryURL(".mov")
    let output = temporaryURL(".png")
    try await writeTestMovie(to: movie, times: times, end: CMTime(value: 1, timescale: 1))
    let original = Data("保留原文件".utf8)
    try original.write(to: output)
    let sheet = try FrameSheet(frames: [0, 2, 4], frameTimes: times, videoSize: size)
    let task = Task {
      try await sheet.export(asset: AVURLAsset(url: movie), to: output) { completed in
        if completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
      }
    }
    do {
      try await task.value
      XCTFail("取消后应停止导出")
    } catch is CancellationError {}
    XCTAssertEqual(try Data(contentsOf: output), original)
  }

  func testRejectsEmptyAndOversizedSheets() {
    XCTAssertThrowsError(try FrameSheet(frames: [], frameTimes: times, videoSize: size))
    let many = (0..<20_000).map { CMTime(value: Int64($0), timescale: 30) }
    XCTAssertThrowsError(try FrameSheet(
      frames: Array(many.indices), frameTimes: many, videoSize: CGSize(width: 1080, height: 1920)))
  }
}
