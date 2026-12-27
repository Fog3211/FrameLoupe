import AVFoundation
import CoreText
import ImageIO
import UniformTypeIdentifiers

private enum SheetError: LocalizedError {
  case invalidSelection, tooLarge, rendering, frame(Int, Error)

  var errorDescription: String? {
    switch self {
    case .invalidSelection: "当前没有可导出的分帧，请重新选择范围。"
    case .tooLarge: "长图尺寸过大，请缩小时间轴选区或增大分帧间隔后再导出。"
    case .rendering: "无法生成 PNG 长图，请检查可用内存和磁盘空间。"
    case let .frame(index, error): "无法读取第 \(index) 帧。\n\(error.localizedDescription)"
    }
  }
}

/// 在弹出保存面板前固定帧号、显示时间和排版。绘制不依赖窗口尺寸或网格滚动位置。
struct FrameSheet {
  let width: Int
  let height: Int
  let columns: Int
  var count: Int { frames.count }
  private let frames: [Int]
  private let frameTimes: [CMTime]
  private let imageSize: CGSize
  private let gap: Int
  private let captionHeight: Int

  init(frames: [Int], frameTimes: [CMTime], videoSize: CGSize) throws {
    let aspect = videoSize.width / videoSize.height
    guard !frames.isEmpty, frames.allSatisfy(frameTimes.indices.contains),
          aspect.isFinite, aspect > 0 else { throw SheetError.invalidSelection }
    self.frames = frames
    self.frameTimes = frameTimes

    // 优先保留清晰度。长选区增加列数、缩小格子，画布最多约 122 MiB，绝不截断帧。
    let preferred = aspect < 1 ? 4 : 3
    let rows = (frames.count + preferred - 1) / preferred
    let firstColumns = (frames.count + rows - 1) / rows
    for w in stride(from: aspect < 1 ? 352 : 480, through: 208, by: -16) {
      let h = max(1, Int(min(1440, (CGFloat(w) / aspect).rounded())))
      let spacing = max(8, w / 32)
      let caption = max(30, w / 10)
      for count in firstColumns...min(8, frames.count) {
        let width = count * (w + spacing) + spacing
        let height = ((frames.count + count - 1) / count) * (h + caption + spacing) + spacing
        guard height <= 32_000, width * height <= 32_000_000 else { continue }
        self.width = width
        self.height = height
        columns = count
        imageSize = CGSize(width: w, height: h)
        gap = spacing
        captionHeight = caption
        return
      }
    }
    throw SheetError.tooLarge
  }

  /// 按从左到右、从上到下的顺序摆放，文字在图片外单独占一行。
  func imageRect(at index: Int) -> CGRect {
    let x = gap + index % columns * (Int(imageSize.width) + gap)
    let y = gap + index / columns * (Int(imageSize.height) + captionHeight + gap)
    return CGRect(origin: CGPoint(x: x, y: y), size: imageSize)
  }

  func export(asset: AVAsset, to url: URL, progress: @Sendable (Int) async -> Void) async throws {
    try Task.checkCancellation()
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw SheetError.rendering }
    context.setFillColor(CGColor(gray: 0.065, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    let generator = AVAssetImageGenerator.precise(asset: asset, maximumSize: imageSize)
    for (index, frame) in frames.enumerated() {
      let time = frameTimes[frame]
      let image: CGImage
      do {
        image = try await generator.exactImage(at: time)
      } catch {
        try Task.checkCancellation()
        throw SheetError.frame(frame, error)
      }
      autoreleasepool { draw(image, at: index, time: time, in: context) }
      await progress(index + 1)
    }
    try Task.checkCancellation()
    guard let image = context.makeImage() else { throw SheetError.rendering }
    try save(image, to: url)
  }

  private func draw(_ image: CGImage, at index: Int, time: CMTime, in context: CGContext) {
    let rect = imageRect(at: index)
    // Core Graphics 的原点在左下角。保留整帧，尤其不能裁掉细长的录屏。
    let box = CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height)
    let fit = AVMakeRect(aspectRatio: CGSize(width: image.width, height: image.height), insideRect: box)
    context.draw(image, in: fit)
    let bar = CGRect(x: box.minX, y: box.minY - CGFloat(captionHeight), width: box.width, height: CGFloat(captionHeight))
    context.setFillColor(CGColor(gray: 0.14, alpha: 1))
    context.fill(bar)

    let fontSize = min(bar.height * 0.49, bar.width / 15)
    let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
    let baseline = bar.midY - (CTFontGetAscent(font) - CTFontGetDescent(font)) / 2
    func label(_ text: String, color: CGColor, trailing: Bool) {
      let string = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
      ])
      let line = CTLineCreateWithAttributedString(string)
      let length = CTLineGetTypographicBounds(line, nil, nil, nil)
      let x = trailing ? bar.maxX - CGFloat(gap) - length : bar.minX + CGFloat(gap)
      context.textPosition = CGPoint(x: x, y: baseline)
      CTLineDraw(line, context)
    }
    label("#\(frames[index])", color: CGColor(red: 0.55, green: 0.79, blue: 1, alpha: 1), trailing: false)
    label(timecode(time.seconds), color: CGColor(gray: 1, alpha: 1), trailing: true)
  }

  private func save(_ image: CGImage, to url: URL) throws {
    // 先在同一卷的临时目录写完 PNG。取消或失败时不动原文件，也不留下半张图。
    let manager = FileManager.default
    let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
    defer { try? manager.removeItem(at: folder) }
    let temporary = folder.appendingPathComponent("frames.png")
    guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw SheetError.rendering }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw SheetError.rendering }
    try Task.checkCancellation()
    if manager.fileExists(atPath: url.path) {
      _ = try manager.replaceItemAt(url, withItemAt: temporary)
    } else {
      try manager.moveItem(at: temporary, to: url)
    }
  }
}
