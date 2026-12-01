# GodotSwfPlayer

<div align="center">

<img src="/docs/assets/icon_color.svg" width="144" alt="GodotSwfPlayer" />

**A Godot plugin for importing and playing SWF timelines**

[简体中文](/docs/README_zh.md) | English | [日本語](/docs/README_ja.md) | [Español](/docs/README_es.md) | [العربية](/docs/README_ar.md)

[![GitHub Stars](https://img.shields.io/github/stars/Yanxiyimengya/godot-swf-player?style=flat&logo=github&label=Stars)](https://github.com/Yanxiyimengya/godot-swf-player/stargazers)
[![Bilibili](https://img.shields.io/badge/Bilibili-烟汐忆梦_YM-FF8800.svg?style=flat-square)](https://space.bilibili.com/481430814)

</div>

GodotSwfPlayer imports `.swf` files as `SwfFilm` resources. Add a `SwfSprite2D` to your scene to play the imported animation, including nested movie clips. The importer stores timelines in a Godot `AnimationLibrary`, and the sprite samples those tracks during playback.

## Quick start

1. Copy [`addons/swf_player`](/addons/swf_player/) into your project's `addons/` directory and enable **swf_player** under **Project → Project Settings → Plugins**.
2. Add a `SwfSprite2D` node. Assign an imported SWF to its **SWF Film** property, or drag the SWF from the FileSystem dock onto the node in the Scene tree.
3. Enable **Playing** in the Inspector to preview the animation. Enable **Interpolate Frames** for smoother transitions, or **Play Once** to stop at the last frame.

## Example

Open this repository as a Godot project, open [`example.tscn`](/example.tscn), and press **F6** to run the scene. The bottom bar lists the imported assets in [`swf/`](/swf/). Select a file to play it from the first frame. The preview fits the window and provides pause and restart controls.

![rocket_landing.swf playback in the Godot example scene](/docs/assets/rocket_landing.gif)

## Playback API

| Task | API |
| --- | --- |
| Control playback | `play()`, `pause()`, `stop()`, `restart()` |
| Seek to a time or frame | `seek(seconds)` or `current_frame` (starts at 1) |
| Play an exported symbol | `set_symbol(symbol_name)` |
| Inspect timelines and tracks | `get_animation_library()`, `get_track_depths()`, `get_track(depth)` |
| Read a placed object's registration point | `get_track_object_position(depth, use_global_position)` |

A track is identified by its SWF display-list depth. Pass `true` for Godot global coordinates. If the current frame has no object at that depth, the position query returns `null`. For nested clips, pass their ancestor depths as the optional `parent_depth_path` argument. See [`SwfSprite2D.gd`](/addons/swf_player/swf_renderer/SwfSprite2D.gd) for the full API.

## Format support

- **Files and timelines** — FWS, CWS and ZWS; nested movie clips and optional frame interpolation.
- **Graphics** — Bitmaps, vector paths, Bézier curves, strokes, gradients, morph shapes, depth masks and static text with embedded glyphs.
- **Audio** — PCM, ADPCM and MP3 for event sounds and streaming audio.
- **Blend modes** — Normal, Layer, Multiply, Screen, Lighten, Darken, Difference, Add, Subtract, Invert, Alpha, Erase, Overlay and HardLight.
- **Filters** — Drop Shadow, Blur, Glow, Bevel, Gradient Glow, Convolution, Color Matrix and Gradient Bevel.

> [!IMPORTANT]
> ZWS uses LZMA compression. Godot has no built-in LZMA decoder, so the plugin decodes it in GDScript. Decompression can be considerably slower than with CWS. Keep this in mind when choosing a format.

## Donations

If you would like to support development, visit the [donation page](https://github.com/Yanxiyimengya/Donate).
