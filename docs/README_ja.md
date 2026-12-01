# GodotSwfPlayer

<div align="center">

<img src="/docs/assets/icon_color.svg" width="144" alt="GodotSwfPlayer" />

**SWF タイムラインをインポートして再生する Godot プラグイン**

[简体中文](/docs/README_zh.md) | [English](/README.md) | 日本語 | [Español](/docs/README_es.md) | [العربية](/docs/README_ar.md)

[![GitHub Stars](https://img.shields.io/github/stars/Yanxiyimengya/godot-swf-player?style=flat&logo=github&label=Stars)](https://github.com/Yanxiyimengya/godot-swf-player/stargazers)
[![Bilibili](https://img.shields.io/badge/Bilibili-烟汐忆梦_YM-FF8800.svg?style=flat-square)](https://space.bilibili.com/481430814)

</div>

GodotSwfPlayer は `.swf` ファイルを `SwfFilm` リソースとしてインポートします。シーンに `SwfSprite2D` を追加すると、入れ子のムービークリップを含むアニメーションを再生できます。インポーターはタイムラインを Godot の `AnimationLibrary` に保存し、再生時にスプライトが各トラックをサンプリングします。

## クイックスタート

1. [`addons/swf_player`](/addons/swf_player/) をプロジェクトの `addons/` ディレクトリにコピーし、**プロジェクト → プロジェクト設定 → プラグイン** で **swf_player** を有効にします。
2. `SwfSprite2D` ノードを追加します。インポートした SWF を **SWF Film** プロパティに割り当てるか、ファイルシステムドックからシーンツリー上のノードへドラッグします。
3. インスペクターで **Playing** を有効にするとプレビューできます。**Interpolate Frames** を有効にすると動きが滑らかになり、**Play Once** を有効にすると最終フレームで停止します。

## サンプル

このリポジトリを Godot プロジェクトとして開き、[`example.tscn`](/example.tscn) を開いて **F6** を押します。下部のバーには [`swf/`](/swf/) 内のインポート済み素材が表示されます。ファイルを選ぶと最初のフレームから再生します。プレビューはウィンドウに合わせて拡大縮小され、一時停止と再再生ができます。

![Godot のサンプルシーンでの rocket_landing.swf の再生プレビュー](/docs/assets/rocket_landing.gif)

## 再生 API

| 操作 | API |
| --- | --- |
| 再生を制御する | `play()`, `pause()`, `stop()`, `restart()` |
| 指定した時刻やフレームに移動する | `seek(seconds)` または `current_frame` (1 から開始) |
| 書き出されたシンボルを再生する | `set_symbol(symbol_name)` |
| タイムラインとトラックを調べる | `get_animation_library()`, `get_track_depths()`, `get_track(depth)` |
| 配置されたオブジェクトの基準点を取得する | `get_track_object_position(depth, use_global_position)` |

トラックは SWF の表示リストにおける深度で識別します。Godot のグローバル座標を取得するには `true` を渡します。現在のフレームのその深度にオブジェクトがなければ `null` が返ります。入れ子のクリップでは、親クリップの深度を順に並べてオプション引数 `parent_depth_path` に渡します。API の詳細は [`SwfSprite2D.gd`](/addons/swf_player/swf_renderer/SwfSprite2D.gd) を参照してください。

## 対応形式

- **ファイルとタイムライン** — FWS、CWS、ZWS、入れ子のムービークリップ、任意のフレーム補間。
- **グラフィックス** — ビットマップ、ベクターパス、ベジェ曲線、ストローク、グラデーション、モーフシェイプ、深度マスク、埋め込みグリフによる静的テキスト。
- **オーディオ** — イベントサウンドとストリーミング音声の PCM、ADPCM、MP3 に対応。
- **ブレンドモード** — Normal、Layer、Multiply、Screen、Lighten、Darken、Difference、Add、Subtract、Invert、Alpha、Erase、Overlay、HardLight。
- **フィルター** — ドロップシャドウ、ぼかし、グロー、ベベル、グラデーショングロー、畳み込み、カラーマトリックス、グラデーションベベル。

> [!IMPORTANT]
> ZWS は LZMA 圧縮を使用します。Godot には LZMA デコーダーが内蔵されていないため、このプラグインでは GDScript で展開します。CWS より大幅に時間がかかる場合があるため、形式を選ぶ際はご注意ください。

## 寄付

開発を支援していただける方は、[寄付ページ](https://github.com/Yanxiyimengya/Donate)をご覧ください。
