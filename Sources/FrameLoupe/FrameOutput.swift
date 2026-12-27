import AppKit
import AVFoundation
import Observation
import UniformTypeIdentifiers

extension VideoSession {
  var canCopyFrame: Bool { hasVideo && !isLoading && !output.isExporting }
  var canExportSheet: Bool { canCopyFrame && !cells.isEmpty }

  /// 在按键当下固定帧号和时间，异步解码期间播放、悬停均可继续。
  func copyFrame(_ index: Int? = nil, to pasteboard: NSPasteboard? = nil) {
    let frame = index ?? displayedFrame
    guard canCopyFrame, let asset = player.currentItem?.asset, frameTimes.indices.contains(frame) else { return }
    output.copy(asset: asset, frame: frame, time: frameTimes[frame], to: pasteboard ?? .general)
  }

  func presentExportPanel() {
    guard canExportSheet, let asset = player.currentItem?.asset,
          let first = cells.first, let last = cells.last else { return }
    do {
      let sheet = try FrameSheet(frames: cells, frameTimes: frameTimes, videoSize: videoSize)
      let panel = NSSavePanel()
      panel.allowedContentTypes = [.png]
      panel.canCreateDirectories = true
      panel.prompt = "导出"
      panel.message = "导出分帧长图 · \(cells.count) 格 · \(sheet.columns) 列 · \(sheet.width) × \(sheet.height) 像素"
      let base = (fileName as NSString?)?.deletingPathExtension ?? "FrameLoupe"
      panel.nameFieldStringValue = "\(base)-分帧-\(first)-\(last).png"
      guard panel.runModal() == .OK, let url = panel.url else { return }
      output.export(sheet, asset: asset, to: url)
    } catch {
      output.failure = FrameOutput.Failure(title: "无法导出分帧长图", message: error.localizedDescription)
    }
  }
}

@MainActor
@Observable
final class FrameOutput {
  enum Status {
    case idle
    case copying
    case exporting(completed: Int, total: Int)
    case success(String, URL?)
  }

  struct Failure {
    let title: String
    let message: String
  }

  private(set) var status = Status.idle
  var failure: Failure?
  @ObservationIgnored private var task: Task<Void, Never>?

  var isExporting: Bool {
    if case .exporting = status { return true }
    return false
  }

  func cancel() {
    task?.cancel()
    task = nil
    status = .idle
  }

  func copy(asset: AVAsset, frame: Int, time: CMTime, to pasteboard: NSPasteboard) {
    cancel()
    let changeCount = pasteboard.changeCount
    status = .copying
    task = Task {
      do {
        let data = try await FrameCapture.png(asset: asset, at: time)
        guard !Task.isCancelled else { return }
        // 解码时用户可能又在其他应用中复制了内容。
        guard pasteboard.changeCount == changeCount else { status = .idle; return }
        try FrameCapture.write(data, to: pasteboard)
        status = .success("已复制第 \(frame) 帧 · \(timecode(time.seconds))", nil)
        try await Task.sleep(for: .seconds(2))
      } catch {
        guard !Task.isCancelled else { return }
        failure = Failure(title: "无法复制当前帧", message: error.localizedDescription)
      }
      status = .idle
    }
  }

  func export(_ sheet: FrameSheet, asset: AVAsset, to url: URL) {
    cancel()
    status = .exporting(completed: 0, total: sheet.count)
    task = Task {
      do {
        try await sheet.export(asset: asset, to: url) { [weak self] completed in
          await self?.updateProgress(completed, total: sheet.count)
        }
        guard !Task.isCancelled else { return }
        status = .success("已导出 \(sheet.count) 格", url)
        try await Task.sleep(for: .seconds(6))
      } catch {
        guard !Task.isCancelled else { return }
        failure = Failure(title: "无法导出分帧长图", message: error.localizedDescription)
      }
      status = .idle
    }
  }

  private func updateProgress(_ completed: Int, total: Int) {
    guard !Task.isCancelled else { return }
    status = .exporting(completed: completed, total: total)
  }
}
