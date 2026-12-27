import AVFoundation
import XCTest

/// 用系统编码器生成指定采样时间的测试视频，不依赖外部文件。
func writeTestMovie(to url: URL, times: [CMTime], end: CMTime, grayLevels: [UInt8]? = nil) async throws {
  if let grayLevels, grayLevels.count != times.count { return XCTFail("每帧需要一个灰度值") }
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 32, AVVideoHeightKey: 32
  ])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
  writer.add(input)
  guard writer.startWriting() else { return XCTFail("无法创建测试视频：\(String(describing: writer.error))") }
  writer.startSession(atSourceTime: .zero)
  let deadline = ContinuousClock.now + .seconds(5)
  for (index, pts) in times.enumerated() {
    while !input.isReadyForMoreMediaData {
      guard ContinuousClock.now < deadline else { return XCTFail("写入测试视频超时") }
      try await Task.sleep(for: .milliseconds(5))
    }
    // 每帧独立分配，避免覆盖编码器尚未处理完的像素。
    var pixel: CVPixelBuffer?
    CVPixelBufferCreate(nil, 32, 32, kCVPixelFormatType_32BGRA, nil, &pixel)
    let frame = try XCTUnwrap(pixel)
    if let grayLevels {
      CVPixelBufferLockBaseAddress(frame, [])
      defer { CVPixelBufferUnlockBaseAddress(frame, []) }
      let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(frame))
      let bgra = 0xFF000000 | UInt32(grayLevels[index]) * 0x010101
      base.initializeMemory(as: UInt32.self, repeating: bgra, count: CVPixelBufferGetDataSize(frame) / 4)
    }
    guard adaptor.append(frame, withPresentationTime: pts) else { return XCTFail("写入测试帧失败") }
  }
  writer.endSession(atSourceTime: end)
  input.markAsFinished()
  await writer.finishWriting()
  if let error = writer.error { throw error }
}
