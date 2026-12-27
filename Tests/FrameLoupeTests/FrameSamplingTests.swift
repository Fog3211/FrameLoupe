import CoreMedia
import XCTest
@testable import FrameLoupe

final class FrameSamplingTests: XCTestCase {
  func testLongStaticIntervalsCountOnlyDistinctFrames() {
    let times = (0...2400).map { CMTime(value: Int64($0), timescale: 1) }
    let frames = VideoSession.sampleFrames(times, in: 0...2400, intervalMs: 100, limit: 20_000)
    XCTAssertEqual(frames, Array(0...2400))
  }

  func testLimitAllowsExactlyTheMaximumInBothModes() {
    let times = (0...5).map { CMTime(value: Int64($0), timescale: 10) }
    for step in [0, 100] {
      XCTAssertEqual(VideoSession.sampleFrames(times, in: 1...4, intervalMs: step, limit: 4), [1, 2, 3, 4])
      XCTAssertNil(VideoSession.sampleFrames(times, in: 1...5, intervalMs: step, limit: 4))
      XCTAssertEqual(VideoSession.sampleFrames(times, in: 3...3, intervalMs: step, limit: 1), [3])
    }
  }

  func testSamplingKeepsTheSelectionOriginAcrossGaps() {
    // 从 30ms 开始每 100ms 取一次。中间跳过静止画面，终点 760ms 不在采样点上。
    let times = [0, 30, 90, 130, 131, 665, 721, 760, 870].map { CMTime(value: $0, timescale: 1000) }
    XCTAssertEqual(VideoSession.sampleFrames(times, in: 1...7, intervalMs: 100, limit: 4), [1, 3, 4, 6])
  }

  func testFractionalFrameRateMatchesRegularSampling() {
    // 以 60000/1001 fps 录制，边界落在两个采样点之间时应取当时正在显示的帧。
    let times = (0...1200).map { CMTime(value: Int64($0) * 1001, timescale: 60_000) }
    let expected = (0...200).map { $0 * 6000 / 1001 }
    XCTAssertEqual(VideoSession.sampleFrames(times, in: 0...1200, intervalMs: 100, limit: 201), expected)
  }
}
