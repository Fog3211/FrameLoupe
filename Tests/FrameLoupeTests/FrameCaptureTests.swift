import AppKit
import AVFoundation
import XCTest
@testable import FrameLoupe

final class FrameCaptureTests: XCTestCase {
  private func captureSecondFrame() async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let second = CMTime(value: 1, timescale: 1)
    try await writeTestMovie(to: url, times: [.zero, second], end: second + second, grayLevels: [0, 255])
    return try await FrameCapture.png(asset: AVURLAsset(url: url), at: second)
  }

  @MainActor
  func testCopiesRequestedFrameAsPNGReadableByAppKit() async throws {
    let png = try await captureSecondFrame()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try FrameCapture.write(png, to: board)

    XCTAssertEqual(board.data(forType: .png), png)
    let image = try XCTUnwrap(NSImage(pasteboard: board))
    XCTAssertEqual(image.size, CGSize(width: 32, height: 32))
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
    let color = try XCTUnwrap(bitmap.colorAt(x: 16, y: 16)?.usingColorSpace(.sRGB))
    XCTAssertGreaterThan(color.redComponent, 0.9)
  }

  @MainActor
  func testInvalidAndCancelledCopiesPreserveClipboard() async throws {
    let png = try await captureSecondFrame()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("原内容", forType: .string)
    let initial = board.changeCount
    XCTAssertThrowsError(try FrameCapture.write(Data(), to: board))
    let copy = Task { @MainActor in try FrameCapture.write(png, to: board) }
    copy.cancel()
    do {
      try await copy.value
      XCTFail("已取消的任务不应写入剪贴板")
    } catch is CancellationError {}
    XCTAssertEqual(board.changeCount, initial)
    XCTAssertEqual(board.string(forType: .string), "原内容")
  }
}
