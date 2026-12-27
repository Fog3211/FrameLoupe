import SwiftUI

/// 网格和胶片条共用加载、失败与重试逻辑。
@MainActor
struct FrameThumbnail: View {
  let session: VideoSession
  let frame: Int
  let compact: Bool

  private enum Phase {
    case loading, ready(CGImage), failed(String)
  }

  @State private var phase = Phase.loading
  @State private var attempt = 0

  var body: some View {
    Color.black.overlay {
      switch phase {
      case .loading:
        if !compact { ProgressView().controlSize(.small) }
      case .ready(let image):
        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: compact ? .fill : .fit)
      case .failed(let message):
        Button { attempt += 1 } label: {
          if compact {
            Image(systemName: "arrow.clockwise.circle").padding(3)
          } else {
            Label("加载失败，重试", systemImage: "arrow.clockwise").font(.caption)
          }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.orange)
        .accessibilityLabel("缩略图加载失败，重试")
        .help("缩略图加载失败，点按重试。\n\(message)")
      }
    }
    .task(id: [frame, attempt]) {
      guard !Task.isCancelled else { return }
      guard let provider = session.thumbnails, session.frameTimes.indices.contains(frame) else {
        phase = .failed("当前帧不可用")
        return
      }
      phase = .loading
      do {
        let image = try await provider.image(frame: frame, at: session.frameTimes[frame])
        try Task.checkCancellation()
        phase = .ready(image)
      } catch {
        guard !Task.isCancelled else { return }
        phase = .failed(error.localizedDescription)
      }
    }
  }
}
