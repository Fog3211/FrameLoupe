import AVFoundation

/// 按需生成缩略图：网格和时间轴只为可见位置请求，结果放进 NSCache，按内存占用淘汰
final class ThumbnailProvider: @unchecked Sendable {
  private let generator: AVAssetImageGenerator
  private let cache = NSCache<NSNumber, CGImage>()

  init(asset: AVAsset) {
    // 格子最大约 320pt，Retina 屏下 640px 足够清晰
    generator = .precise(asset: asset, maximumSize: CGSize(width: 640, height: 640))
    cache.totalCostLimit = 300 * 1024 * 1024
  }

  func image(frame: Int, at time: CMTime) async throws -> CGImage {
    try Task.checkCancellation()
    let key = frame as NSNumber
    if let cached = cache.object(forKey: key) { return cached }
    let image = try await generator.exactImage(at: time)
    cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }
}
