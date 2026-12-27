// 用 CoreGraphics 绘制 1024×1024 的应用图标：深蓝底上的 3×3 帧网格（印样），
// 中间被选中的一帧放大、发光、带红框，对应 App 里帧网格的「当前帧」
// 用法：swift scripts/render-icon.swift Support/Icon/icon-1024.png（一般通过 scripts/make-icon.sh 调用）
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let space = CGColorSpaceCreateDeviceRGB()

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
  CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}
func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
  CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
/// macOS 图标的连续曲率圆角方形，用超椭圆近似
func squircle(_ c: CGPoint, _ half: CGFloat, n: CGFloat = 5.2) -> CGPath {
  let path = CGMutablePath()
  for i in 0...1000 {
    let t = CGFloat(i) / 1000 * 2 * .pi, co = cos(t), si = sin(t)
    let p = CGPoint(x: c.x + pow(abs(co), 2 / n) * half * (co < 0 ? -1 : 1), y: c.y + pow(abs(si), 2 / n) * half * (si < 0 ? -1 : 1))
    i == 0 ? path.move(to: p) : path.addLine(to: p)
  }
  path.closeSubpath()
  return path
}
func fill(_ ctx: CGContext, _ path: CGPath, _ g: CGGradient, from: CGPoint, to: CGPoint) {
  ctx.saveGState()
  ctx.addPath(path)
  ctx.clip()
  ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  ctx.restoreGState()
}

let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// 翻转成左上角为原点，方便按设计稿坐标画
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

// 1. 底板：投影、蓝色渐变、顶部柔光
let body = squircle(CGPoint(x: 512, y: 512), 412)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 30, color: rgb(0x050B2E, 0.4))
ctx.addPath(body)
ctx.setFillColor(rgb(0x14245F))
ctx.fillPath()
ctx.restoreGState()
fill(ctx, body, gradient([rgb(0x4A86FF), rgb(0x2453D8), rgb(0x0F1B5E)], [0, 0.45, 1]),
  from: CGPoint(x: 330, y: 100), to: CGPoint(x: 694, y: 924))
ctx.saveGState()
ctx.addPath(body)
ctx.clip()
ctx.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.26), rgb(0xFFFFFF, 0)]), startCenter: CGPoint(x: 512, y: 120), startRadius: 0,
  endCenter: CGPoint(x: 512, y: 120), endRadius: 600, options: [])

// 2. 3×3 帧网格，中间一格留给选中帧
let area = CGRect(x: 206, y: 270, width: 612, height: 484)
let gap: CGFloat = 34
let tileW = (area.width - 2 * gap) / 3
let tileH = (area.height - 2 * gap) / 3
for row in 0..<3 {
  for col in 0..<3 where !(row == 1 && col == 1) {
    let rect = CGRect(x: area.minX + CGFloat(col) * (tileW + gap), y: area.minY + CGFloat(row) * (tileH + gap), width: tileW, height: tileH)
    let tile = roundedRect(rect, 24)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: rgb(0x050B2E, 0.25))
    ctx.addPath(tile)
    ctx.setFillColor(rgb(0xFFFFFF, 0.14))
    ctx.fillPath()
    ctx.restoreGState()
    // 玻璃质感：上亮下暗 + 顶部细高光
    fill(ctx, tile, gradient([rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0.04)]), from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
    ctx.addPath(roundedRect(rect.insetBy(dx: 1.5, dy: 1.5), 22.5))
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.22))
    ctx.setLineWidth(3)
    ctx.strokePath()
  }
}

// 3. 选中帧：放大、白底页面截图、红框外发光
let cell = CGRect(x: area.minX + tileW + gap, y: area.minY + tileH + gap, width: tileW, height: tileH)
let selected = cell.insetBy(dx: -tileW * 0.22, dy: -tileH * 0.22)
let page = roundedRect(selected, 30)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 22), blur: 56, color: rgb(0x050B2E, 0.6))
ctx.addPath(page)
ctx.setFillColor(rgb(0xFFFFFF))
ctx.fillPath()
ctx.restoreGState()
fill(ctx, page, gradient([rgb(0xFFFFFF), rgb(0xE6EBF7)]), from: CGPoint(x: 0, y: selected.minY), to: CGPoint(x: 0, y: selected.maxY))
let inset: CGFloat = 26
let lineH = (selected.height - inset * 2 - 2 * 18) / 3
let lines: [(CGFloat, UInt32)] = [(1, 0x2F6BFF), (1, 0xC5D1EE), (0.48, 0xD9E1F4)]
for (i, (widthRatio, color)) in lines.enumerated() {
  let rect = CGRect(x: selected.minX + inset, y: selected.minY + inset + CGFloat(i) * (lineH + 18),
    width: (selected.width - inset * 2) * widthRatio, height: lineH)
  ctx.addPath(roundedRect(rect, 10))
  ctx.setFillColor(rgb(color))
  ctx.fillPath()
}
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 36, color: rgb(0xFF3B30, 0.75))
ctx.addPath(roundedRect(selected.insetBy(dx: -15, dy: -15), 42))
ctx.setStrokeColor(rgb(0xFF3B30))
ctx.setLineWidth(17)
ctx.strokePath()
ctx.restoreGState()

ctx.restoreGState()  // 结束底板裁剪

ctx.addPath(body)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.14))
ctx.setLineWidth(4)
ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("wrote \(output)")
