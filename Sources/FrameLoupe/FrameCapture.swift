import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

private enum CaptureError: LocalizedError {
  case unexpectedFrame, encoding, pasteboard

  var errorDescription: String? {
    switch self {
    case .unexpectedFrame: "解码器返回了其他时间的画面。"
    case .encoding: "无法生成 PNG 图片。"
    case .pasteboard: "无法写入剪贴板，请重试。"
    }
  }
}

extension AVAssetImageGenerator {
  /// 缩略图和导出共用取帧规则。默认不限制尺寸，保留视频的显示方向。
  static func precise(asset: AVAsset, maximumSize: CGSize = .zero) -> AVAssetImageGenerator {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    generator.maximumSize = maximumSize
    return generator
  }

  func exactImage(at time: CMTime) async throws -> CGImage {
    try Task.checkCancellation()
    let (image, actualTime) = try await image(at: time)
    try Task.checkCancellation()
    // 部分解码器即使请求越界也会返回画面。
    guard actualTime.isNumeric, actualTime == time else { throw CaptureError.unexpectedFrame }
    return image
  }
}

enum FrameCapture {
  static func png(asset: AVAsset, at time: CMTime) async throws -> Data {
    let image = try await AVAssetImageGenerator.precise(asset: asset).exactImage(at: time)
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { throw CaptureError.encoding }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CaptureError.encoding }
    try Task.checkCancellation()
    return data as Data
  }

  @MainActor
  static func write(_ png: Data, to pasteboard: NSPasteboard) throws {
    // 确认数据可用并检查取消后再替换剪贴板，避免取帧失败时清空用户原来的内容。
    let item = NSPasteboardItem()
    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
          CGImageSourceGetType(source) == UTType.png.identifier as CFString,
          CGImageSourceGetStatus(source) == .statusComplete,
          item.setData(png, forType: .png) else { throw CaptureError.encoding }
    try Task.checkCancellation()
    pasteboard.clearContents()
    guard pasteboard.writeObjects([item]) else { throw CaptureError.pasteboard }
  }
}
