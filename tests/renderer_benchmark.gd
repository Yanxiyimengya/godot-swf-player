extends SceneTree

## Graphical, deterministic benchmark. Both revisions render the same ticks.
## --script tests/renderer_benchmark.gd -- <output-prefix> [frames]
var sprites: Array[SwfSprite2D] = []

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if DisplayServer.get_name() == "headless":
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var output := args[0] if !args.is_empty() else "user://renderer"
	var frames := int(args[1]) if args.size() > 1 else 600
	var mode := args[2] if args.size() > 2 else "demos"
	var capture := args.size() > 3 && args[3] == "capture"
	root.size = Vector2i(1280, 720)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var films: Array[SwfFilm] = []
	for name: String in ["tween_animation", "nested_movieclips", "filters", "masking", "bitmap_rendering"]:
		films.append(load("res://swf/" + name + ".swf") as SwfFilm)
	if mode in ["sequence", "sequence_offset", "same_texture"]:
		films = [preload("renderer_fixtures.gd").movie(mode != "same_texture", 1 if mode == "same_texture" else 16)]
		var atlas_path := "res://addons/swf_player/swf_phaser/SwfBitmapAtlas.gd"
		if ResourceLoader.exists(atlas_path):
			load(atlas_path).pack(films[0])
	for i in range(50):
		var sprite := SwfSprite2D.new()
		sprite.centered = false
		sprite.audio_enabled = false
		sprite.swf_film = films[i % films.size()]
		sprite.position = Vector2(i % 10 * 128, i / 10 * 144)
		sprite.scale = Vector2.ONE * minf(120.0 / sprite.swf_film.stage_rect.size.x, 136.0 / sprite.swf_film.stage_rect.size.y)
		root.add_child(sprite)
		sprite.pause()
		if mode == "sequence_offset": sprite.seek(float(i % 32) / 30)
		sprites.append(sprite)
	var samples: Array[float] = []
	var draws := 0.0
	var objects := 0.0
	var texture_bytes := 0.0
	var buffer_bytes := 0.0
	var static_bytes := 0.0
	var wall_started := 0
	var wall_finished := 0
	for tick in range(180 + frames):
		if tick == 180: wall_started = Time.get_ticks_usec()
		var started := Time.get_ticks_usec()
		for sprite in sprites:
			sprite.advance(1.0 / 30.0, true)
		await RenderingServer.frame_post_draw
		if tick >= 180:
			samples.append((Time.get_ticks_usec() - started) / 1000.0)
			draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
			objects += Performance.get_monitor(Performance.OBJECT_COUNT)
			texture_bytes += Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
			buffer_bytes += Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)
			static_bytes += Performance.get_monitor(Performance.MEMORY_STATIC)
			wall_finished = Time.get_ticks_usec()
		if capture && tick in [179, 239, 359]:
			root.get_texture().get_image().save_png(output + "-" + str(tick) + ".png")
		await process_frame
	samples.sort()
	var total := 0.0
	for value in samples: total += value
	print("RENDER_BENCH ", JSON.stringify({"frames": frames, "instances": 50, "mode": mode,
		"mean_ms": total / frames, "fps": 1000.0 * frames / total,
		"median_ms": samples[frames / 2], "p95_ms": samples[int(frames * 0.95)],
		"draw_calls": draws / frames, "objects": objects / frames,
		"texture_bytes": texture_bytes / frames, "buffer_bytes": buffer_bytes / frames,
		"static_bytes": static_bytes / frames,
		"wall_ms": float(wall_finished - wall_started) / 1000 / frames,
		"wall_fps": 1000000.0 * frames / (wall_finished - wall_started)}))
	for sprite in sprites: sprite.free()
	await process_frame
	quit()
