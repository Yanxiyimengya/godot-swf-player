# GodotSwfPlayer

<div align="center">

<img src="/docs/assets/icon_color.svg" width="144" alt="GodotSwfPlayer" />

**Un complemento de Godot para importar y reproducir líneas de tiempo SWF**

[简体中文](/docs/README_zh.md) | [English](/README.md) | [日本語](/docs/README_ja.md) | Español | [العربية](/docs/README_ar.md)

[![GitHub Stars](https://img.shields.io/github/stars/Yanxiyimengya/godot-swf-player?style=flat&logo=github&label=Stars)](https://github.com/Yanxiyimengya/godot-swf-player/stargazers)
[![Bilibili](https://img.shields.io/badge/Bilibili-烟汐忆梦_YM-FF8800.svg?style=flat-square)](https://space.bilibili.com/481430814)

</div>

GodotSwfPlayer importa archivos `.swf` como recursos `SwfFilm`. Añade un `SwfSprite2D` a la escena para reproducir la animación importada, incluidos los clips de película anidados. El importador almacena las líneas de tiempo en un `AnimationLibrary` de Godot y el sprite muestrea esas pistas durante la reproducción.

## Inicio rápido

1. Copia [`addons/swf_player`](/addons/swf_player/) en el directorio `addons/` de tu proyecto y activa **swf_player** en **Proyecto → Ajustes del proyecto → Complementos**.
2. Añade un nodo `SwfSprite2D`. Asigna un SWF importado a la propiedad **SWF Film** o arrástralo desde el panel Sistema de archivos hasta el nodo en el árbol de la escena.
3. Activa **Playing** en el Inspector para previsualizar la animación. Activa **Interpolate Frames** para suavizar las transiciones o **Play Once** para detener la reproducción en el último fotograma.

## Ejemplo

Abre este repositorio como un proyecto de Godot, abre [`example.tscn`](/example.tscn) y pulsa **F6** para ejecutar la escena. La barra inferior muestra los recursos importados de [`swf/`](/swf/). Selecciona un archivo para reproducirlo desde el primer fotograma. La vista previa se ajusta al tamaño de la ventana y ofrece controles para pausar y volver a reproducir.

![Vista previa de rocket_landing.swf en la escena de ejemplo de Godot](/docs/assets/rocket_landing.gif)

## API de reproducción

| Tarea | API |
| --- | --- |
| Controlar la reproducción | `play()`, `pause()`, `stop()`, `restart()` |
| Saltar a un tiempo o fotograma | `seek(seconds)` o `current_frame` (empieza en 1) |
| Reproducir un símbolo exportado | `set_symbol(symbol_name)` |
| Consultar líneas de tiempo y pistas | `get_animation_library()`, `get_track_depths()`, `get_track(depth)` |
| Obtener el punto de registro de un objeto colocado | `get_track_object_position(depth, use_global_position)` |

Cada pista se identifica por su profundidad en la lista de visualización SWF. Pasa `true` para obtener coordenadas globales de Godot. Si el fotograma actual no tiene ningún objeto a esa profundidad, la consulta devuelve `null`. Para clips anidados, pasa las profundidades de los clips antecesores en el argumento opcional `parent_depth_path`. Consulta la API completa en [`SwfSprite2D.gd`](/addons/swf_player/swf_renderer/SwfSprite2D.gd).

## Formatos compatibles

- **Archivos y líneas de tiempo** — FWS, CWS, ZWS, clips de película anidados e interpolación de fotogramas opcional.
- **Gráficos** — Mapas de bits, trazados vectoriales, curvas de Bézier, contornos, degradados, transformaciones de forma, máscaras por profundidad y texto estático con glifos incrustados.
- **Audio** — PCM, ADPCM y MP3 para sonidos de evento y audio en flujo continuo.
- **Modos de fusión** — Normal, Layer, Multiply, Screen, Lighten, Darken, Difference, Add, Subtract, Invert, Alpha, Erase, Overlay y HardLight.
- **Filtros** — Sombra paralela, desenfoque, resplandor, bisel, resplandor degradado, convolución, matriz de color y bisel degradado.

> [!IMPORTANT]
> ZWS usa compresión LZMA. Godot carece de un decodificador LZMA integrado, por lo que el complemento lo decodifica en GDScript. La descompresión puede ser considerablemente más lenta que con CWS. Tenlo en cuenta al elegir el formato.

## Donaciones

Si quieres apoyar el desarrollo del proyecto, visita la [página de donaciones](https://github.com/Yanxiyimengya/Donate).
