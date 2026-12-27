import AppKit
import AVFoundation
import XCTest
@testable import FrameLoupe

final class VideoSessionTests: XCTestCase {
  private struct PlayerTimeout: Error {}

  @MainActor
  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
      guard ContinuousClock.now < deadline else { throw PlayerTimeout() }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  @MainActor
  private func openMovie() async throws -> VideoSession {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    let times = [0, 2, 3, 4].map { CMTime(value: $0, timescale: 1) }
    try await writeTestMovie(to: url, times: times, end: CMTime(value: 6, timescale: 1), grayLevels: [0, 85, 170, 255])
    let session = VideoSession()
    session.player.isMuted = true
    session.open(url)
    try await waitUntil { session.player.currentItem?.status == .readyToPlay || session.errorMessage != nil }
    XCTAssertNil(session.errorMessage)
    XCTAssertEqual(session.frameTimes, times)
    return session
  }

  @MainActor
  func testResumePreservesPositionInsideFirstAndLastFrames() async throws {
    let session = try await openMovie()
    let player = session.player
    for seconds in [1.2, 4.8] {
      let time = CMTime(seconds: seconds, preferredTimescale: 600)
      let finished = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
      XCTAssertTrue(finished)
      session.togglePlay()
      try await waitUntil { player.timeControlStatus == .playing }
      session.togglePlay()
      XCTAssertGreaterThanOrEqual(player.currentTime().seconds, seconds - 0.01)
    }
  }

  @MainActor
  func testPlayDuringRapidPreviewRestoresOriginalPosition() async throws {
    let session = try await openMovie()
    let player = session.player
    let time = CMTime(seconds: 1.2, preferredTimescale: 600)
    _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    session.skim(2)
    session.skim(3)
    session.endSkim(2)
    XCTAssertEqual(session.skimFrame, 3)
    session.togglePlay()
    try await waitUntil { player.timeControlStatus == .playing }
    session.togglePlay()
    XCTAssertNil(session.skimFrame)
    XCTAssertEqual(player.currentTime().seconds, 1.2, accuracy: 0.25)
  }

  @MainActor
  func testHighlightIsClearedOnBothSidesOfSelection() async throws {
    let session = try await openMovie()
    session.setRange(start: 1, end: 2)
    XCTAssertNil(session.activeCellFrame)
    session.seek(toFrame: 2)
    XCTAssertEqual(session.activeCellFrame, 2)
    session.seek(toFrame: 3)
    XCTAssertNil(session.activeCellFrame)
    session.resetRange()
    XCTAssertEqual(session.activeCellFrame, 3)
  }

  @MainActor
  func testCopyUsesPreviewAtKeyPressEvenIfMouseLeaves() async throws {
    let session = try await openMovie()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    session.skim(3)
    session.copyFrame(to: board)
    session.endSkim()
    try await waitUntil { board.data(forType: .png) != nil || session.output.failure != nil }
    XCTAssertEqual(session.currentFrame, 0)
    let data = try XCTUnwrap(board.data(forType: .png))
    let image = try XCTUnwrap(NSBitmapImageRep(data: data))
    let color = try XCTUnwrap(image.colorAt(x: 16, y: 16)?.usingColorSpace(.sRGB))
    XCTAssertGreaterThan(color.redComponent, 0.9)
  }

  @MainActor
  func testPendingCopyDoesNotOverwriteNewerClipboardContent() async throws {
    let session = try await openMovie()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    session.copyFrame(2, to: board)
    board.clearContents()
    board.setString("新的复制内容", forType: .string)
    try await waitUntil {
      if case .copying = session.output.status { return false }
      return true
    }
    XCTAssertNil(session.output.failure)
    XCTAssertEqual(board.string(forType: .string), "新的复制内容")
  }

  @MainActor
  func testThumbnailCanBeRetriedAfterFailure() async throws {
    let session = try await openMovie()
    let thumbnails = try XCTUnwrap(session.thumbnails)
    do {
      _ = try await thumbnails.image(frame: 0, at: CMTime(value: 60, timescale: 1))
      XCTFail("视频结束后的时间不应返回缩略图")
    } catch {
      XCTAssertFalse(error is CancellationError)
    }
    let image = try await thumbnails.image(frame: 0, at: .zero)
    XCTAssertEqual(image.width, 32)
    XCTAssertEqual(image.height, 32)
  }
}
