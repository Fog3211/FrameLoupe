import AppKit
import SwiftUI

/// 时间轴（参考 Final Cut）：刻度尺 + 缩略图胶片条。
/// 悬停扫视预览，单击定位，拖动框选一段只对这段分帧，拖黄色把手微调选区，Esc 清除选区。
/// 横轴按真实时间排布，可变帧率录屏里帧号和时间不成正比。
@MainActor
struct TimelineBar: View {
  let session: VideoSession
  /// 框选 / 拖把手过程中的临时选区，松手才提交（提交会重建网格）
  @State private var draftRange: ClosedRange<Int>?
  @State private var hoverX: CGFloat?

  private enum Edge { case lower, upper }
  private let rulerHeight: CGFloat = 16
  private let stripHeight: CGFloat = 54
  /// 拖动超过这个距离才算框选，否则按单击定位处理
  private let dragThreshold: CGFloat = 3

  var body: some View {
    GeometryReader { geo in
      let width = geo.size.width
      let range = draftRange ?? session.rangeStart...session.rangeEnd
      let hasSelection = draftRange != nil || !session.isFullRange
      VStack(spacing: 3) {
        Ruler(start: startSeconds, end: endSeconds)
          .frame(height: rulerHeight)
        ZStack(alignment: .topLeading) {
          Filmstrip(session: session, width: width, height: stripHeight)
          if hasSelection {
            selectionOverlay(range, width: width)
          }
          if let hoverX {
            Rectangle()
              .fill(.white.opacity(0.85))
              .frame(width: 1, height: stripHeight)
              .offset(x: hoverX)
              .allowsHitTesting(false)
          }
          playhead.offset(x: x(session.currentFrame, width) - 1)
          if hasSelection {
            handle(.lower, range: range, width: width)
            handle(.upper, range: range, width: width)
          }
        }
        .frame(width: width, height: stripHeight)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
          // 拖动期间由手势决定预览帧，避免鼠标悬停覆盖已约束到选区内的位置。
          guard draftRange == nil else { return }
          switch phase {
          case .active(let point):
            hoverX = point.x
            session.skim(frame(atX: point.x, width))
          case .ended:
            hoverX = nil
            session.endSkim()
          }
        }
        .gesture(stripGesture(width: width))
      }
      .coordinateSpace(name: "strip")
    }
    .frame(height: rulerHeight + 3 + stripHeight)
  }

  private func stripGesture(width: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        guard abs(value.translation.width) >= dragThreshold else { return }
        let anchor = frame(atX: value.startLocation.x, width)
        let current = frame(atX: value.location.x, width)
        draftRange = min(anchor, current)...max(anchor, current)
        hoverX = min(max(value.location.x, 0), width)
        session.skim(current)
      }
      .onEnded { value in
        if let draftRange {
          session.setRange(start: draftRange.lowerBound, end: draftRange.upperBound)
          hoverX = nil
          session.endSkim()
        } else {
          session.seek(toFrame: frame(atX: value.location.x, width))
        }
        draftRange = nil
      }
  }

  private func selectionOverlay(_ range: ClosedRange<Int>, width: CGFloat) -> some View {
    let lower = x(range.lowerBound, width)
    let upper = max(x(range.upperBound, width), lower + 6)
    return ZStack(alignment: .topLeading) {
      // 选区外压暗
      Rectangle().fill(.black.opacity(0.6)).frame(width: lower, height: stripHeight)
      Rectangle().fill(.black.opacity(0.6)).frame(width: max(width - upper, 0), height: stripHeight).offset(x: upper)
      RoundedRectangle(cornerRadius: 4)
        .strokeBorder(Color(nsColor: .systemYellow), lineWidth: 2.5)
        .frame(width: upper - lower, height: stripHeight)
        .offset(x: lower)
    }
    .allowsHitTesting(false)
  }

  private func handle(_ edge: Edge, range: ClosedRange<Int>, width: CGFloat) -> some View {
    let position = edge == .lower ? x(range.lowerBound, width) : x(range.upperBound, width)
    return RoundedRectangle(cornerRadius: 2.5)
      .fill(Color(nsColor: .systemYellow))
      .overlay {
        Capsule().fill(.black.opacity(0.45)).frame(width: 2, height: 16)
      }
      .frame(width: 10, height: stripHeight)
      .frame(width: 20, height: stripHeight)  // 加大可点区域
      .contentShape(Rectangle())
      .offset(x: edge == .lower ? position - 5 : position - 15)
      .onHover { inside in
        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
      }
      .gesture(
        DragGesture(minimumDistance: 0, coordinateSpace: .named("strip"))
          .onChanged { value in
            // 用原始端点加拖动距离，避免按下把手不同位置时选区跳动。
            let start = session.rangeStart
            let end = session.rangeEnd
            let origin = x(edge == .lower ? start : end, width)
            let proposed = frame(atX: origin + value.translation.width, width)
            let target = edge == .lower ? min(proposed, end) : max(proposed, start)
            draftRange = edge == .lower ? target...end : start...target
            hoverX = x(target, width)
            session.skim(target)
          }
          .onEnded { _ in
            if let draftRange { session.setRange(start: draftRange.lowerBound, end: draftRange.upperBound) }
            draftRange = nil
            hoverX = nil
            session.endSkim()
          }
      )
  }

  private var playhead: some View {
    Rectangle()
      .fill(Color(nsColor: .systemRed))
      .frame(width: 2, height: stripHeight + 6)
      .overlay(alignment: .top) {
        Image(systemName: "arrowtriangle.down.fill")
          .font(.system(size: 9))
          .foregroundStyle(Color(nsColor: .systemRed))
          .offset(y: -8)
      }
      .offset(y: -3)
      .allowsHitTesting(false)
  }

  private var startSeconds: Double { session.seconds(ofFrame: 0) }
  private var endSeconds: Double { session.seconds(ofFrame: session.frameCount - 1) }

  private func x(_ frame: Int, _ width: CGFloat) -> CGFloat {
    let span = endSeconds - startSeconds
    guard span > 0 else { return 0 }
    return CGFloat((session.seconds(ofFrame: frame) - startSeconds) / span) * width
  }

  private func frame(atX px: CGFloat, _ width: CGFloat) -> Int {
    guard width > 0 else { return 0 }
    let ratio = Double(min(max(px, 0), width) / width)
    return session.frame(atSeconds: startSeconds + ratio * (endSeconds - startSeconds))
  }
}

/// 刻度尺：按宽度自动挑刻度间隔，大约每 90pt 一个标签
private struct Ruler: View {
  let start: Double
  let end: Double
  private static let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]

  var body: some View {
    Canvas { context, size in
      let span = max(end - start, 0.001)
      let target = span * 90 / max(size.width, 1)
      let step = Self.steps.first { $0 >= target } ?? 600
      var t = (start / step).rounded(.up) * step
      while t <= end + 1e-9 {
        let x = CGFloat((t - start) / span) * size.width
        context.fill(Path(CGRect(x: x, y: size.height - 5, width: 1, height: 5)), with: .color(.secondary))
        let label = Text(Self.label(t, step: step))
          .font(.system(size: 9.5, design: .monospaced))
          .foregroundColor(.secondary)
        context.draw(label, at: CGPoint(x: x + 3, y: size.height - 3), anchor: .bottomLeading)
        t += step
      }
    }
  }

  private static func label(_ seconds: Double, step: Double) -> String {
    let minutes = Int(seconds) / 60
    let rest = seconds - Double(minutes * 60)
    return step < 1 ? String(format: "%d:%04.1f", minutes, rest) : String(format: "%d:%02d", minutes, Int(rest.rounded()))
  }
}

/// 胶片条：按时间等距铺满缩略图
@MainActor
private struct Filmstrip: View {
  let session: VideoSession
  let width: CGFloat
  let height: CGFloat

  var body: some View {
    let count = max(1, Int((width / (height * session.videoAspect)).rounded(.up)))
    let start = session.seconds(ofFrame: 0)
    let span = session.seconds(ofFrame: session.frameCount - 1) - start
    HStack(spacing: 0) {
      ForEach(0..<count, id: \.self) { i in
        let time = start + (Double(i) + 0.5) / Double(count) * span
        FrameThumbnail(session: session, frame: session.frame(atSeconds: time), compact: true)
          .frame(width: width / CGFloat(count), height: height)
          .clipped()
      }
    }
    .background(.black)
    .clipShape(RoundedRectangle(cornerRadius: 4))
  }
}
