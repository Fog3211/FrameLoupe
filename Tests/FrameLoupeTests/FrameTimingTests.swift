import AVFoundation
import XCTest
@testable import FrameLoupe

final class FrameTimingTests: XCTestCase {
  private func time(_ ticks: Int64) -> CMTime { CMTime(value: ticks, timescale: 600) }

  func testSkipsEmptyBuffersAndDecodeOnlyFrames() throws {
    let empty = try CMSampleBuffer(
      dataBuffer: nil, formatDescription: nil, numSamples: 0, sampleTimings: [], sampleSizes: [])
    let timing = CMSampleTimingInfo(duration: time(20), presentationTimeStamp: time(60), decodeTimeStamp: .zero)
    let hidden = try CMSampleBuffer(
      dataBuffer: nil, formatDescription: nil, numSamples: 1, sampleTimings: [timing], sampleSizes: [])
    hidden.sampleAttachments[0][.doNotDisplay] = true

    var times: [CMTime] = [.zero]
    try VideoSession.appendFrameTimes(from: empty, to: &times)
    try VideoSession.appendFrameTimes(from: hidden, to: &times)
    XCTAssertEqual(times, [.zero])
  }

  func testSharedTimingUsesOutputPTSAndSkipsOnlyHiddenSamples() throws {
    // 一条时序信息描述四帧，第二帧只用于解码，不应压缩后续帧的时间。
    let timing = CMSampleTimingInfo(duration: time(20), presentationTimeStamp: time(60), decodeTimeStamp: .invalid)
    let buffer = try CMSampleBuffer(
      dataBuffer: nil, formatDescription: nil, numSamples: 4, sampleTimings: [timing], sampleSizes: [])
    try buffer.setOutputPresentationTimeStamp(time(30))
    buffer.sampleAttachments[1][.doNotDisplay] = true

    var times: [CMTime] = []
    try VideoSession.appendFrameTimes(from: buffer, to: &times)
    XCTAssertEqual(times, [30, 70, 90].map(time))
  }

  func testRepeatedVariableRateClipKeepsBothEditsAndGap() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await writeTestMovie(to: url, times: [0, 20, 60].map(time), end: time(80))
    let asset = AVURLAsset(url: url)
    defer { withExtendedLifetime(asset) {} }
    let tracks = try await asset.loadTracks(withMediaType: .video)
    let source = try XCTUnwrap(tracks.first)
    let composition = AVMutableComposition()
    let track = try XCTUnwrap(composition.addMutableTrack(
      withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let range = CMTimeRange(start: .zero, duration: time(80))
    try track.insertTimeRange(range, of: source, at: .zero)
    try track.insertTimeRange(range, of: source, at: time(100))

    let times = try await VideoSession.readFrameTimes(asset: composition, track: track)
    XCTAssertEqual(times, [0, 20, 60, 100, 120, 160].map(time))
  }
}
