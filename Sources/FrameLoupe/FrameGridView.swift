import SwiftUI

@MainActor
struct FrameGridView: View {
  @Bindable var session: VideoSession
  /// 格子宽度，像「照片」一样用滑块调
  @AppStorage("cellWidth") private var cellWidth = 160.0

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      if let notice = session.cellNotice {
        Text(notice)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .padding(24)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: cellWidth), spacing: 10)], spacing: 10) {
              ForEach(session.cells, id: \.self) { frame in
                FrameCell(session: session, frame: frame)
              }
            }
            .padding(16)
          }
          .onChange(of: session.scrollTarget) { _, target in
            guard let target else { return }
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .center) }
          }
        }
        .id(session.loadID)
      }
    }
  }

  private var header: some View {
    HStack(spacing: 14) {
      Picker("分帧间隔", selection: $session.intervalMs) {
        ForEach(VideoSession.intervalOptions, id: \.self) { ms in
          Text(intervalLabel(ms)).tag(ms)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
      .help("分帧间隔：每隔多久取一帧放进网格")

      Text("\(session.cells.count) 格")
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(.secondary)

      if !session.isFullRange { selectionChip }

      Spacer()

      HStack(spacing: 6) {
        Image(systemName: "square.grid.3x3.fill").font(.system(size: 10))
        Slider(value: $cellWidth, in: 120...320).frame(width: 110).controlSize(.mini)
        Image(systemName: "square.grid.2x2.fill").font(.system(size: 13))
      }
      .foregroundStyle(.secondary)
      .help("调整格子大小")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
  }

  /// 选区提示：在时间轴上拖动框选后出现，点 × 或按 Esc 清除
  private var selectionChip: some View {
    let start = session.seconds(ofFrame: session.rangeStart)
    let end = session.seconds(ofFrame: session.rangeEnd)
    return HStack(spacing: 6) {
      Text("选区 \(timecode(start)) – \(timecode(end)) · \(end - start, specifier: "%.3f")s")
        .font(.system(size: 11, design: .monospaced))
      Button { session.resetRange() } label: { Image(systemName: "xmark.circle.fill") }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help("清除选区（Esc）")
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 3)
    .background(Capsule().fill(Color(nsColor: .systemYellow).opacity(0.16)))
    .foregroundStyle(Color(nsColor: .systemYellow))
  }

  private func intervalLabel(_ ms: Int) -> String {
    switch ms {
    case 0: "每帧"
    case let ms where ms >= 1000: "\(ms / 1000)s"
    default: "\(ms)ms"
    }
  }
}

@MainActor
private struct FrameCell: View {
  let session: VideoSession
  let frame: Int
  @State private var isHovered = false

  var body: some View {
    let isActive = session.activeCellFrame == frame
    let red = Color(nsColor: .systemRed)
    ZStack(alignment: .bottom) {
      FrameThumbnail(session: session, frame: frame, compact: false)
      // 时间码叠在画面底部，省掉单独的标签行
      HStack {
        Text("#\(frame)").fontWeight(.semibold)
        Spacer()
        Text(timecode(session.seconds(ofFrame: frame)))
      }
      .font(.system(size: 10.5, design: .monospaced))
      .foregroundStyle(.white)
      .padding(.horizontal, 7)
      .padding(.top, 14)
      .padding(.bottom, 5)
      .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
      .allowsHitTesting(false)
    }
    .aspectRatio(session.videoAspect, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .overlay(
      RoundedRectangle(cornerRadius: 6).strokeBorder(
        isActive ? red : .white.opacity(isHovered ? 0.7 : 0.1),
        lineWidth: isActive ? 2.5 : (isHovered ? 1.5 : 1))
    )
    .scaleEffect(isHovered ? 1.02 : 1)
    .animation(.easeOut(duration: 0.12), value: isHovered)
    .contentShape(RoundedRectangle(cornerRadius: 6))
    .onTapGesture { session.seek(toFrame: frame) }
    .onHover { inside in
      isHovered = inside
      // 悬停即在上方大画面预览，移开回到当前帧；单击才真正跳过去
      if inside { session.skim(frame) } else { session.endSkim(frame) }
    }
    .contextMenu {
      Button("复制这一帧") { session.copyFrame(frame) }
        .disabled(!session.canCopyFrame)
      Divider()
      Button("从这一帧开始分帧") {
        session.setRange(start: frame, end: max(frame, session.rangeEnd))
      }
      Button("分帧到这一帧为止") {
        session.setRange(start: min(frame, session.rangeStart), end: frame)
      }
      if !session.isFullRange {
        Divider()
        Button("清除选区") { session.resetRange() }
      }
    }
  }
}
