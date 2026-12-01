# GodotSwfPlayer

<div align="center">

<img src="/docs/assets/icon_color.svg" width="144" alt="GodotSwfPlayer" />

**用于导入和播放 SWF 时间轴的 Godot 插件**

简体中文 | [English](/README.md) | [日本語](/docs/README_ja.md) | [Español](/docs/README_es.md) | [العربية](/docs/README_ar.md)

[![GitHub Stars](https://img.shields.io/github/stars/Yanxiyimengya/godot-swf-player?style=flat&logo=github&label=Stars)](https://github.com/Yanxiyimengya/godot-swf-player/stargazers)
[![Bilibili](https://img.shields.io/badge/Bilibili-烟汐忆梦_YM-FF8800.svg?style=flat-square)](https://space.bilibili.com/481430814)

</div>

GodotSwfPlayer 将 `.swf` 文件导入为 `SwfFilm` 资源。将 `SwfSprite2D` 添加到场景中，即可播放导入的动画，包括嵌套影片剪辑。导入器将时间轴存入 Godot 的 `AnimationLibrary`，精灵在播放时采样其中的轨道。

## 快速开始

1. 将 [`addons/swf_player`](/addons/swf_player/) 复制到项目的 `addons/` 目录，在 **项目 → 项目设置 → 插件** 中启用 **swf_player**。
2. 添加 `SwfSprite2D` 节点。将已导入的 SWF 赋给 **SWF Film** 属性，也可以将它从文件系统面板拖到场景树中的节点上。
3. 在检查器中启用 **Playing** 预览动画。启用 **Interpolate Frames** 可让过渡更平滑，启用 **Play Once** 可在末帧停止。

## 示例

在 Godot 中打开本仓库的项目，打开 [`example.tscn`](/example.tscn) 并按 **F6** 运行场景。底栏列出 [`swf/`](/swf/) 下已导入的素材，选择一个文件即可从第一帧播放。预览随窗口等比缩放，底栏提供暂停和重播。

![rocket_landing.swf 在 Godot 示例场景中的播放预览](/docs/assets/rocket_landing.gif)

## 播放 API

| 用途 | API |
| --- | --- |
| 控制播放 | `play()`, `pause()`, `stop()`, `restart()` |
| 定位到指定时间或帧 | `seek(seconds)` 或 `current_frame` (从 1 开始) |
| 播放已导出的元件 | `set_symbol(symbol_name)` |
| 查看时间轴与轨道 | `get_animation_library()`, `get_track_depths()`, `get_track(depth)` |
| 读取已放置对象的注册点 | `get_track_object_position(depth, use_global_position)` |

轨道由 SWF 显示列表的深度标识。传入 `true` 可获取 Godot 全局坐标。当前帧在该深度上没有对象时，查询返回 `null`。对于嵌套剪辑，可通过可选参数 `parent_depth_path` 传入各级父剪辑的深度。完整接口见 [`SwfSprite2D.gd`](/addons/swf_player/swf_renderer/SwfSprite2D.gd)。

## 格式支持

- **文件与时间轴** — 支持 FWS、CWS 和 ZWS、嵌套影片剪辑及可选的帧间插值。
- **图形** — 位图、矢量路径、贝塞尔曲线、描边、渐变、形变、深度遮罩及使用内嵌字形的静态文本。
- **音频** — 支持 PCM、ADPCM 和 MP3 事件声音及流音频。
- **混合模式** — Normal、Layer、Multiply、Screen、Lighten、Darken、Difference、Add、Subtract、Invert、Alpha、Erase、Overlay 和 HardLight。
- **滤镜** — 投影、模糊、发光、斜角、渐变发光、卷积、颜色矩阵和渐变斜角。

> [!IMPORTANT]
> ZWS 解码依赖 LZMA 编码，由于 Godot 没有实现基于此编码的解压缩算法，因此在 GDScript 中原生解码，解压缩效率对比 CWS 可能会有很大的差距，请谨慎考虑使用。

## 捐赠

如果你愿意支持项目开发，欢迎访问[捐赠页面](https://github.com/Yanxiyimengya/Donate)。
