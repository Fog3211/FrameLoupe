import SwiftUI

@MainActor
struct ContentView: View {
  let session: VideoSession
  @State private var actualSize = false
  @State private var isDropTargeted = false

  var body: some View {
    Group {
      if session.hasVideo {
        VSplitView {
          VStack(spacing: 0) {
            stage
            controlBar
            TimelineBar(session: session)
              .id(session.loadID)
              .padding(.horizontal, 16)
              .padding(.top, 4)
              .padding(.bottom, 14)
          }
          // 帧网格才是主角：上半区封顶，窗口拉高时多出来的空间都给网格
          .frame(minHeight: 380, maxHeight: 540)
          FrameGridView(session: session)
            .frame(minHeight: 220)
        }
      } else {
        EmptyStateView(session: session)
      }
    }
    .frame(minWidth: 860, minHeight: 680)
    // 看片类工具统一用深色，避免界面颜色干扰对画面的判断
    .preferredColorScheme(.dark)
    .navigationTitle(session.fileName ?? "FrameLoupe")
    .navigationSubtitle(subtitle)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button { session.presentOpenPanel() } label: { Label("打开", systemImage: "folder") }
          .help("打开视频（⌘O），也可以直接拖进窗口")
      }
      if session.hasVideo {
        ToolbarItemGroup(placement: .primaryAction) {
          Button { session.copyFrame() } label: { Label("复制当前帧", systemImage: "doc.on.doc") }
            .disabled(!session.canCopyFrame)
            .help("复制当前帧的原始画面（⌘C）")
          Button { session.presentExportPanel() } label: {
            Label("导出长图", systemImage: "square.and.arrow.down")
              .labelStyle(.titleAndIcon)
          }
          .disabled(!session.canExportSheet)
          .help("将当前网格的全部 \(session.cells.count) 格导出为 PNG 分帧长图（⇧⌘E）")
        }
      }
    }
    .overlay(alignment: .bottom) { FrameOutputStatus(output: session.output).padding(.bottom, 20) }
    .overlay { loadingOverlay }
    .overlay { dropOverlay }
    // 整个窗口都能接住拖进来的视频；播放画面上盖了一层 SwiftUI 视图，避免原生播放视图吞掉拖拽
    .dropDestination(for: URL.self) { urls, _ in
      guard let url = urls.first else { return false }
      session.open(url)
      return true
    } isTargeted: { isDropTargeted = $0 }
    .alert(
      session.output.failure?.title ?? "无法打开视频",
      isPresented: Binding(
        get: { session.errorMessage != nil || session.output.failure != nil },
        set: { presented in
          if !presented {
            session.dismissError()
            session.output.failure = nil
          }
        })
    ) {
      Button("好") {}
    } message: {
      Text(session.output.failure?.message ?? session.errorMessage ?? "")
    }
  }

  private var subtitle: String {
    guard session.hasVideo else { return "" }
    return "\(Int(session.videoSize.width))×\(Int(session.videoSize.height)) · \(session.frameCount) 帧 · 平均 \(String(format: "%.2f", session.averageFPS)) fps"
  }

  private var stage: some View {
    Group {
      if actualSize {
        // 1 个视频像素对应 1 个屏幕像素，方便看 1px 级别的偏移
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        ScrollView([.horizontal, .vertical]) {
          PlayerView(player: session.player)
            .frame(width: session.videoSize.width / scale, height: session.videoSize.height / scale)
            .overlay { clickToPlay }
        }
      } else {
        PlayerView(player: session.player)
          .overlay { clickToPlay }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.black)
  }

  /// 点画面播放 / 暂停；同时让拖拽落在 SwiftUI 层上
  private var clickToPlay: some View {
    Color.clear
      .contentShape(Rectangle())
      .onTapGesture { session.togglePlay() }
  }

  /// 画面下方的控制条：左时间码、中播放控制、右帧号与原始尺寸
  private var controlBar: some View {
    let skimming = session.skimFrame != nil
    return HStack(spacing: 0) {
      HStack(spacing: 8) {
        Text(timecode(session.seconds(ofFrame: session.displayedFrame)))
          .font(.system(size: 20, weight: .semibold, design: .monospaced))
          .foregroundStyle(skimming ? Color(nsColor: .systemYellow) : .primary)
        if skimming {
          Text("预览")
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(nsColor: .systemYellow).opacity(0.2)))
            .foregroundStyle(Color(nsColor: .systemYellow))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 22) {
        transportButton("backward.frame.fill", help: "上一帧（←）") { session.stepFrame(-1) }
        transportButton(session.isPlaying ? "pause.fill" : "play.fill", help: "播放 / 暂停（空格）", size: 20) {
          session.togglePlay()
        }
        transportButton("forward.frame.fill", help: "下一帧（→）") { session.stepFrame(1) }
      }

      HStack(spacing: 14) {
        Text("帧 \(session.displayedFrame) / \(session.frameCount - 1)")
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(.secondary)
        Toggle(isOn: $actualSize) { Image(systemName: "1.magnifyingglass") }
          .toggleStyle(.button)
          .buttonStyle(.borderless)
          .help("原始尺寸：按视频原始分辨率显示，可滚动查看像素细节")
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
  }

  private func transportButton(_ symbol: String, help: String, size: CGFloat = 15, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: size, weight: .medium))
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(help)
  }

  @ViewBuilder
  private var loadingOverlay: some View {
    if let name = session.loadingName, session.hasVideo {
      ProgressView("正在读取「\(name)」…")
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
  }

  @ViewBuilder
  private var dropOverlay: some View {
    if isDropTargeted {
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
          Label("松开以打开视频", systemImage: "film")
            .font(.title2.weight(.medium))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
        }
        .padding(8)
        .allowsHitTesting(false)
    }
  }
}

@MainActor
private struct FrameOutputStatus: View {
  let output: FrameOutput

  var body: some View {
    Group {
      switch output.status {
      case .idle:
        EmptyView()
      case .copying:
        ProgressView("正在复制当前帧…").controlSize(.small)
      case let .exporting(completed, total):
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 5) {
            Text(completed == total ? "正在写入 PNG…" : "正在导出长图  \(completed) / \(total)")
              .monospacedDigit()
            ProgressView(value: Double(completed), total: Double(total))
              .frame(width: 220)
          }
          Button("取消") { output.cancel() }
        }
      case let .success(message, url):
        HStack(spacing: 12) {
          Label(message, systemImage: "checkmark.circle.fill")
          if let url {
            Button("在 Finder 中显示") {
              NSWorkspace.shared.activateFileViewerSelecting([url])
              output.cancel()
            }
          }
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
  }
}

@MainActor
private struct EmptyStateView: View {
  let session: VideoSession

  var body: some View {
    VStack(spacing: 16) {
      if let name = session.loadingName {
        ProgressView("正在读取「\(name)」…")
      } else {
        Image(systemName: "film.stack")
          .font(.system(size: 52, weight: .light))
          .foregroundStyle(.secondary)
        Text("把录屏拖到这里").font(.title.weight(.semibold))
        Text("也可以点击下面的按钮，或在 Finder 里右键视频 →「打开方式」→ FrameLoupe")
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
        Button { session.presentOpenPanel() } label: {
          Label("选择视频…", systemImage: "folder").padding(.horizontal, 8)
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        Text("支持 mp4 / mov / m4v 等系统能播放的格式")
          .font(.caption)
          .foregroundStyle(.tertiary)
      }
    }
    .padding(48)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      RoundedRectangle(cornerRadius: 16)
        .strokeBorder(Color(nsColor: .separatorColor), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
        .padding(24)
    }
  }
}
