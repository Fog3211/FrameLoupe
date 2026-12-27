import AVFoundation
import SwiftUI

/// 只负责显示画面的播放器视图；播放控制全部走 VideoSession，不用系统自带的控制条
struct PlayerView: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> PlayerLayerView {
    let view = PlayerLayerView()
    view.playerLayer.player = player
    return view
  }

  func updateNSView(_ view: PlayerLayerView, context: Context) {
    view.playerLayer.player = player
  }
}

final class PlayerLayerView: NSView {
  var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func makeBackingLayer() -> CALayer {
    let layer = AVPlayerLayer()
    layer.videoGravity = .resizeAspect
    layer.backgroundColor = NSColor.black.cgColor
    return layer
  }
}
