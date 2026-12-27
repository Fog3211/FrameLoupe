import AVFoundation
import AppKit
import Observation
import UniformTypeIdentifiers

/// 当前打开的视频：帧时间表、播放器、播放位置、分帧网格都在这里
@MainActor
@Observable
final class VideoSession {
  /// 分帧间隔可选项（毫秒），0 表示每帧
  static let intervalOptions = [0, 50, 100, 250, 500, 1000]
  /// 网格只渲染可见格子，但格子总数过多时布局与滚动条计算会变慢
  static let maxCells = 20_000

  let player = AVPlayer()
  let output = FrameOutput()
  private(set) var fileName: String?
  /// 每次成功打开视频都换一个，网格据此整体重建
  private(set) var loadID = UUID()
  /// 正在读取的文件名；读取期间旧视频保持可用，成功后才整体替换
  private(set) var loadingName: String?
  private(set) var errorMessage: String?
  /// 每一帧真实的显示时间戳（升序），帧号即下标
  private(set) var frameTimes: [CMTime] = []
  private(set) var videoSize: CGSize = .zero
  private(set) var thumbnails: ThumbnailProvider?
  private(set) var currentFrame = 0 {
    didSet { updateActiveCell() }
  }
  private(set) var isPlaying = false
  /// 鼠标扫过网格 / 时间轴时临时预览的帧；不改变 currentFrame，移开后画面回到当前帧
  private(set) var skimFrame: Int?
  private(set) var rangeStart = 0
  private(set) var rangeEnd = 0
  /// 网格里每一格对应的帧号（升序、不重复）
  private(set) var cells: [Int] = []
  /// 格子数超上限时的提示，此时 cells 为空
  private(set) var cellNotice: String?
  /// 当前帧所在格子的帧号，只在变化时写入，避免播放时所有格子跟着刷新
  private(set) var activeCellFrame: Int?
  /// 键盘跳格后请求网格滚动到该帧
  private(set) var scrollTarget: Int?
  var intervalMs = 100 {
    didSet { rebuildCells() }
  }

  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var pendingSeek: CMTime?
  @ObservationIgnored private var inFlightSeek: CMTime?
  @ObservationIgnored private var playAfterSeek = false
  @ObservationIgnored private var skimOrigin: CMTime?
  @ObservationIgnored private var timeObserver: Any?

  init() {
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 60), queue: .main
    ) { [weak self] time in
      MainActor.assumeIsolated { self?.playerTicked(time) }
    }
  }

  deinit {
    if let timeObserver { player.removeTimeObserver(timeObserver) }
  }

  var hasVideo: Bool { !frameTimes.isEmpty }
  var isLoading: Bool { loadingName != nil }
  var isFullRange: Bool { rangeStart == 0 && rangeEnd == frameCount - 1 }
  /// 画面上正在显示的帧：扫视时是预览帧，否则是当前帧
  var displayedFrame: Int { skimFrame ?? currentFrame }
  var frameCount: Int { frameTimes.count }
  var videoAspect: CGFloat {
    videoSize.height > 0 ? videoSize.width / videoSize.height : 16 / 9
  }
  var averageFPS: Double {
    guard let first = frameTimes.first, let last = frameTimes.last, frameTimes.count > 1 else { return 0 }
    let span = (last - first).seconds
    return span > 0 ? Double(frameTimes.count - 1) / span : 0
  }

  func seconds(ofFrame index: Int) -> Double { frameTimes[index].seconds }

  // MARK: - 打开视频

  func presentOpenPanel() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie]
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url { open(url) }
  }

  func open(_ url: URL) {
    loadTask?.cancel()
    loadTask = Task { await load(url) }
  }

  func dismissError() {
    errorMessage = nil
  }

  private func load(_ url: URL) async {
    pause()
    loadingName = url.lastPathComponent
    errorMessage = nil

    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    do {
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        throw LoadError.noVideoTrack
      }
      let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
      let times = try await Self.readFrameTimes(asset: asset, track: track)
      // 读取期间又打开了别的视频，结果作废，状态由新的加载负责
      guard !Task.isCancelled else { return }
      guard !times.isEmpty else { throw LoadError.noFrames }

      let rotated = size.applying(transform)
      // 旧视频的复制请求作废。已经选好保存位置的长图可按原选区继续导出。
      if !output.isExporting { output.cancel() }
      fileName = url.lastPathComponent
      videoSize = CGSize(width: abs(rotated.width), height: abs(rotated.height))
      frameTimes = times
      thumbnails = ThumbnailProvider(asset: asset)
      rangeStart = 0
      rangeEnd = times.count - 1
      loadID = UUID()
      pendingSeek = nil
      inFlightSeek = nil
      scrollTarget = nil
      player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
      rebuildCells()
      seek(toFrame: 0)
    } catch {
      guard !Task.isCancelled else { return }
      // 打开失败时保留当前视频，只提示错误
      errorMessage = (error as? LoadError)?.message
        ?? "\(error.localizedDescription)\n\n如果是 mkv / webm 等系统不支持的格式，可以先转成 mp4：\nffmpeg -i 输入文件 -c:v libx264 -pix_fmt yuv420p out.mp4"
    }
    loadingName = nil
  }

  /// 直通读取（不解码）视频轨的全部采样，拿到每一帧真实的显示时间戳。
  /// 录屏多为可变帧率（画面不动就不出帧），不能用帧率去推算帧的位置。
  nonisolated static func readFrameTimes(asset: AVAsset, track: AVAssetTrack) async throws -> [CMTime] {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? LoadError.noFrames }

    var times: [CMTime] = []
    while let buffer = output.copyNextSampleBuffer() {
      try Task.checkCancellation()
      try appendFrameTimes(from: buffer, to: &times)
    }
    if reader.status == .failed { throw reader.error ?? LoadError.noFrames }
    // 采样按解码顺序给出，有 B 帧时和显示顺序不同
    times.sort()
    return times
  }

  /// 输出 PTS 已在影片时间轴上。即使编辑列表多次引用同一段媒体，每次也都有自己的时间。
  /// 跳过空的段边界标记和裁剪点之前仅为解码准备的参考帧。
  nonisolated static func appendFrameTimes(from buffer: CMSampleBuffer, to times: inout [CMTime]) throws {
    let count = buffer.numSamples
    guard count > 0 else { return }
    let attachments = buffer.sampleAttachments
    if count == 1 {
      let time = buffer.outputPresentationTimeStamp
      if time.isNumeric, attachments[0][.doNotDisplay] as? Bool != true { times.append(time) }
      return
    }

    // 等间隔的多个采样可以共用一条 timing，此时 duration 表示单个采样的时长。
    let timing = try buffer.outputSampleTimingInfos()
    guard timing.count == 1 || timing.count == count else { throw LoadError.invalidTiming }
    for index in 0..<count where attachments[index][.doNotDisplay] as? Bool != true {
      let time: CMTime
      if timing.count == 1 {
        time = timing[0].presentationTimeStamp + CMTimeMultiply(timing[0].duration, multiplier: Int32(index))
      } else {
        time = timing[index].presentationTimeStamp
      }
      if time.isNumeric { times.append(time) }
    }
  }

  // MARK: - 播放与定位

  private func pause() {
    playAfterSeek = false
    player.pause()
    isPlaying = false
  }

  /// 可变帧率视频中，一帧可能持续数秒。预览前记录精确播放位置，包括尚未完成的跳转。
  private var playbackPosition: CMTime {
    if let target = skimOrigin ?? pendingSeek ?? inFlightSeek { return target }
    let time = player.currentTime()
    return time.isNumeric ? time : frameTimes[currentFrame]
  }

  /// 暂停并精确跳到某一帧
  func seek(toFrame index: Int) {
    guard hasVideo else { return }
    pause()
    skimFrame = nil
    skimOrigin = nil
    currentFrame = clampFrame(index)
    show(frameTimes[currentFrame])
  }

  /// 扫视预览：画面临时显示这一帧，当前帧不变
  func skim(_ index: Int) {
    guard hasVideo else { return }
    let frame = clampFrame(index)
    guard frame != skimFrame else { return }
    pause()
    if skimOrigin == nil { skimOrigin = playbackPosition }
    skimFrame = frame
    show(frameTimes[frame])
  }

  /// 结束扫视、画面回到当前帧。传入帧号时只在仍在预览这一帧时才结束，
  /// 避免鼠标从格子 A 移到 B 时，A 的离开事件晚到把 B 的预览取消掉
  func endSkim(_ index: Int? = nil) {
    guard let skimFrame, index == nil || index == skimFrame else { return }
    let origin = playbackPosition
    self.skimFrame = nil
    skimOrigin = nil
    show(origin)
  }

  private func clampFrame(_ index: Int) -> Int {
    min(max(index, 0), frameTimes.count - 1)
  }

  private func show(_ time: CMTime) {
    pendingSeek = time
    if inFlightSeek == nil { performPendingSeek() }
  }

  /// 拖动时间轴会连续发起 seek：同一时刻只跑一个，跑完再追最新目标，避免排队卡顿
  private func performPendingSeek() {
    guard let target = pendingSeek else {
      inFlightSeek = nil
      if playAfterSeek {
        playAfterSeek = false
        player.play()
      }
      return
    }
    pendingSeek = nil
    inFlightSeek = target
    let id = loadID
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.loadID == id else { return }
        self.performPendingSeek()
      }
    }
  }

  func togglePlay() {
    guard hasVideo else { return }
    if playAfterSeek || player.timeControlStatus != .paused {
      pause()
      return
    }
    // 最后一帧也有时长。只有真正播完才回到开头，普通续播保留帧内的进度。
    if let duration = player.currentItem?.duration, duration.isNumeric, playbackPosition >= duration {
      seek(toFrame: 0)
    } else {
      endSkim()
    }
    if inFlightSeek != nil {
      playAfterSeek = true
    } else {
      player.play()
    }
  }

  func stepFrame(_ delta: Int) {
    seek(toFrame: currentFrame + delta)
  }

  /// 跳到上一格 / 下一格，并让网格滚动过去
  func jumpCell(_ delta: Int) {
    guard !cells.isEmpty else { return }
    let current = lastIndex(in: cells, notAfter: currentFrame)
    let next = min(max((current ?? -1) + delta, 0), cells.count - 1)
    seek(toFrame: cells[next])
    scrollTarget = cells[next]
  }

  private func playerTicked(_ time: CMTime) {
    let playing = player.timeControlStatus != .paused
    if playing != isPlaying { isPlaying = playing }
    // seek 过程中播放器时间会短暂回到旧位置，以 seek 目标为准；扫视时画面位置不代表当前帧
    guard inFlightSeek == nil, skimFrame == nil, hasVideo else { return }
    let frame = frameIndex(at: time)
    if frame != currentFrame { currentFrame = frame }
  }

  private func frameIndex(at time: CMTime) -> Int {
    lastIndex(in: frameTimes, notAfter: time) ?? 0
  }

  /// 某个时刻正在显示的帧（时间轴按真实时间排布，可变帧率下帧号和时间不成正比）
  func frame(atSeconds seconds: Double) -> Int {
    frameIndex(at: CMTime(seconds: seconds + 1e-6, preferredTimescale: 1_000_000))
  }

  // MARK: - 分帧网格

  func setRange(start: Int, end: Int) {
    guard hasVideo else { return }
    let last = frameCount - 1
    rangeStart = min(max(start, 0), last)
    rangeEnd = min(max(end, rangeStart), last)
    rebuildCells()
  }

  func setRangeStart() {
    setRange(start: currentFrame, end: rangeEnd < currentFrame ? frameCount - 1 : rangeEnd)
  }

  func setRangeEnd() {
    setRange(start: rangeStart > currentFrame ? 0 : rangeStart, end: currentFrame)
  }

  func resetRange() {
    setRange(start: 0, end: frameCount - 1)
  }

  private func rebuildCells() {
    guard hasVideo else { return }
    if let frames = Self.sampleFrames(
      frameTimes, in: rangeStart...rangeEnd, intervalMs: intervalMs, limit: Self.maxCells
    ) {
      cells = frames
      cellNotice = nil
    } else {
      cells = []
      cellNotice = "分帧数量超过上限 \(Self.maxCells) 格。请加大间隔，或先用「设为起点 / 终点」缩小范围。"
    }
    updateActiveCell()
  }

  /// 从选区起点等距取样，只有实际格数超过上限时才返回 nil。
  nonisolated static func sampleFrames(
    _ times: [CMTime], in range: ClosedRange<Int>, intervalMs: Int, limit: Int
  ) -> [Int]? {
    if intervalMs == 0 { return range.count <= limit ? Array(range) : nil }
    let start = times[range.lowerBound]
    let end = times[range.upperBound]
    let step = Int64(intervalMs)
    var index = range.lowerBound
    var frames = [index]
    while index < range.upperBound {
      // 直接跳到下一帧出现后的首个采样点，跳过静止画面中的重复采样。
      let delta = times[index + 1] - start
      let ms = delta.convertScale(1000, method: .roundTowardPositiveInfinity).value
      let tick = (ms + step - 1) / step
      let target = start + CMTime(value: tick * step, timescale: 1000)
      guard target <= end else { break }
      guard frames.count < limit else { return nil }
      let next = lastIndex(in: times, notAfter: target) ?? index + 1
      index = min(range.upperBound, max(index + 1, next))
      frames.append(index)
    }
    return frames
  }

  private func updateActiveCell() {
    guard (rangeStart...rangeEnd).contains(currentFrame) else {
      if activeCellFrame != nil { activeCellFrame = nil }
      return
    }
    let active = lastIndex(in: cells, notAfter: currentFrame).map { cells[$0] }
    if active != activeCellFrame { activeCellFrame = active }
  }
}

private enum LoadError: Error {
  case noVideoTrack
  case noFrames
  case invalidTiming

  var message: String {
    switch self {
    case .noVideoTrack: "这个文件里没有视频轨。"
    case .noFrames: "没有读到任何视频帧，文件可能已损坏。"
    case .invalidTiming: "无法读取视频帧的显示时间。"
    }
  }
}

/// 有序数组中最后一个不大于 value 的元素下标；都比 value 大时返回 nil
private func lastIndex<T: Comparable>(in array: [T], notAfter value: T) -> Int? {
  var low = 0
  var high = array.count
  while low < high {
    let mid = (low + high) / 2
    if value < array[mid] { high = mid } else { low = mid + 1 }
  }
  return low == 0 ? nil : low - 1
}

/// 秒数格式化为 mm:ss.SSS
func timecode(_ seconds: Double) -> String {
  let ms = max(0, Int((seconds * 1000).rounded()))
  return String(format: "%02d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
}
