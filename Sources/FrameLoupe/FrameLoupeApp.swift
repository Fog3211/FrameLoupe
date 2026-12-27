import AppKit
import SwiftUI

@main
struct FrameLoupeApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var session = VideoSession()

  var body: some Scene {
    Window("FrameLoupe", id: "main") {
      ContentView(session: session)
        .onAppear {
          appDelegate.onOpen = { session.open($0) }
          if let url = appDelegate.pendingURL {
            appDelegate.pendingURL = nil
            session.open(url)
          }
        }
    }
    .defaultSize(width: 1180, height: 880)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("打开视频…") { session.presentOpenPanel() }
          .keyboardShortcut("o")
        Button("导出分帧长图…") { session.presentExportPanel() }
          .keyboardShortcut("e", modifiers: [.command, .shift])
          .disabled(!session.canExportSheet)
      }
      CommandGroup(replacing: .pasteboard) {
        Button("复制当前帧") { session.copyFrame() }
          .keyboardShortcut("c")
          .disabled(!session.canCopyFrame)
      }
      // 快捷键放在菜单里：不依赖焦点在哪个控件上，菜单栏里也能看到
      CommandMenu("播放") {
        Group {
          Button(session.isPlaying ? "暂停" : "播放") { session.togglePlay() }
            .keyboardShortcut(.space, modifiers: [])
          Divider()
          Button("上一帧") { session.stepFrame(-1) }
            .keyboardShortcut(.leftArrow, modifiers: [])
          Button("下一帧") { session.stepFrame(1) }
            .keyboardShortcut(.rightArrow, modifiers: [])
          Button("上一格") { session.jumpCell(-1) }
            .keyboardShortcut(.leftArrow, modifiers: .shift)
          Button("下一格") { session.jumpCell(1) }
            .keyboardShortcut(.rightArrow, modifiers: .shift)
          Divider()
          Button("当前帧设为起点") { session.setRangeStart() }
            .keyboardShortcut("[", modifiers: [])
          Button("当前帧设为终点") { session.setRangeEnd() }
            .keyboardShortcut("]", modifiers: [])
          Button("清除选区") { session.resetRange() }
            .keyboardShortcut(.escape, modifiers: [])
        }
        .disabled(!session.hasVideo)
      }
    }
  }
}

/// 接收 Finder「打开方式」、拖到 Dock 图标上的文件；窗口还没出现时先暂存
final class AppDelegate: NSObject, NSApplicationDelegate {
  var onOpen: ((URL) -> Void)?
  var pendingURL: URL?

  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first else { return }
    if let onOpen { onOpen(url) } else { pendingURL = url }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
