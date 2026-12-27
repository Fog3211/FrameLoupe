# FrameLoupe

macOS 原生逐帧检视工具：拖入录屏，按真实时间戳铺成帧网格，毫秒级定位前端动效与一帧闪断问题。

- **真实帧时间戳**：直通读取视频轨每一帧的显示时间（已按编辑列表换算到影片时间轴，跳过仅用于解码的参考帧），可变帧率（VFR）录屏也不会错位
- **零容差精确取帧**：播放器跳帧、缩略图、单帧复制与长图导出全部使用 zero-tolerance 精确解码
- **悬停扫视与区间框选**：时间轴 / 网格悬停即预览，拖动黄框只对感兴趣的那一段分帧
- **一键输出**：支持原分辨率复制当前帧到剪贴板（`⌘C`），或将当前网格导出为带帧号与时间戳的 PNG 分帧长图（`⇧⌘E`）
- **轻量原生**：纯 Swift / SwiftUI 编写，零第三方依赖，支持 **macOS 14+（Apple Silicon）**

![FrameLoupe 主界面：时间轴与分帧网格中一眼定位 #27（00:00.900）的单帧闪烁](docs/app-screenshot.png)

*使用仓库自带的示例视频 [docs/demo-ui-motion.mp4](docs/demo-ui-motion.mp4) 演示——无需播放，在胶片条和帧网格里就能直接看到 `#27 · 00:00.900` 的单帧布局闪烁。*

### 导出分帧长图效果（`⇧⌘E`）

![FrameLoupe 分帧长图导出示例：捕获 #27（00:00.900）的单帧偏移闪烁](docs/contact-sheet-sample.png)

*上图由 FrameLoupe `⇧⌘E` 直接导出，保留每帧原始比例并附带帧号与毫秒时间戳。*

## 下载与使用

1. 前往 [Releases](https://github.com/Fog3211/FrameLoupe/releases) 下载 `FrameLoupe-0.1.0-arm64.zip` 并解压
2. 将 `FrameLoupe.app` 拖入 `/Applications`

> 当前版本为本地 ad-hoc 签名，尚未做 Apple 开发者公证。首次打开若提示「无法验证开发者 / 已损坏」，可在终端执行：
>
> ```bash
> xattr -cr /Applications/FrameLoupe.app
> ```
>
> 也可以按下方步骤自行从源码构建。

## 快捷键

| 按键 | 作用 |
|---|---|
| `←` / `→` | 上一帧 / 下一帧 |
| `⇧←` / `⇧→` | 上一格 / 下一格 |
| `空格` | 播放 / 暂停 |
| `[` / `]` | 当前帧设为选区起点 / 终点 |
| `Esc` | 清除选区 |
| `⌘O` | 打开视频 |
| `⌘C` | 复制当前帧（PNG 原图） |
| `⇧⌘E` | 导出当前网格为分帧长图（PNG） |

支持 `mp4` / `mov` / `m4v` 等系统原生支持的视频格式（故意未注册 `public.movie`，避免混进 `.ts` TypeScript 文件的「打开方式」列表）。如果是 `mkv` / `webm`，可先转码：

```bash
ffmpeg -i input.webm -c:v libx264 -pix_fmt yuv420p out.mp4
```

## 构建与测试

```bash
swift test                      # 运行单元测试
./scripts/build-app.sh          # 生成 build/FrameLoupe.app
cp -R build/FrameLoupe.app /Applications/
```

开发时可以直接用 Xcode 打开 `Package.swift`。图标由 `scripts/render-icon.swift` 绘制，修改后运行 `./scripts/make-icon.sh` 重新生成 `Support/FrameLoupe.icns`。

## License

[MIT](LICENSE)
