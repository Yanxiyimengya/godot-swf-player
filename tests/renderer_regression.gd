extends SceneTree

const Assets = preload("../addons/swf_player/swf_renderer/SwfAssets.gd")
const SwfCompositor = preload("../addons/swf_player/swf_renderer/SWFCompositor.gd")
const Atlas = preload("../addons/swf_player/swf_phaser/SwfBitmapAtlas.gd")
const Fixtures = preload("renderer_fixtures.gd")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, message: String) -> void:
	if !value:
		failures += 1
		printerr("FAIL ", message)

func run() -> void:
	if DisplayServer.get_name() == "headless":
		quit(2)
		return
	root.size = Vector2i(512, 512)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var film := Fixtures.movie()
	var a: RefCounted = Assets.acquire(film)
	var b: RefCounted = Assets.acquire(film)
	check(a == b, "instances share immutable assets")
	var weak: WeakRef = weakref(a)
	a = null
	b = null
	check(weak.get_ref() == null, "weak asset pool releases unused assets")
	var repeated := Fixtures.movie()
	repeated.shapes[200] = {"fills": [{"type": 64, "bitmap": 1}], "lines": []}
	Atlas.pack(repeated)
	check(!(repeated.images[1] is AtlasTexture) && repeated.images[2] is AtlasTexture, "repeat fills stay outside atlases")
	var singleton := SwfFilm.new()
	singleton.images[1] = film.images[1]
	Atlas.pack(singleton)
	check(!(singleton.images[1] is AtlasTexture), "single bitmap avoids atlas overhead")
	var same_texture := Fixtures.movie(false, 1)
	compare(await capture(same_texture, false, false), await capture(same_texture, true, false), "same texture contiguous batching")
	var reference: Image = await capture(film, false, false)
	var references: Array[Image] = []
	for variant: int in range(4):
		references.append(await capture(film, false, true, variant))
	Atlas.pack(film)
	check(film.images[1] is AtlasTexture, "multiple bitmaps become atlas regions")
	check(film.images[1].atlas == film.images[16].atlas, "regions share one texture")
	compare(reference, await capture(film, true, false), "atlas + adjacent bitmap batching")
	for variant: int in range(4):
		compare(references[variant], await capture(film, true, true, variant), "clamp/repeat/solid/mask/filter/transform " + str(variant))
	var path := "user://renderer_atlas_regression.res"
	check(ResourceSaver.save(film, path) == OK, "atlas resource saves")
	var restored := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as SwfFilm
	check(restored != null && restored.images[1] is AtlasTexture, "atlas resource reloads")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await check_players(film)
	print("RENDER_REGRESSION ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	quit(0 if failures == 0 else 1)

func entry(primitives: Array, matrix := Transform2D.IDENTITY, mask := false) -> Dictionary:
	return {"primitives": primitives, "matrix": matrix, "bounds": matrix * Rect2(0, 0, 64, 64),
		"multiply": Color(0.8, 1, 0.7, 0.8), "add": Color(0.05, 0, 0.02, 0), "mask_only": mask}

func capture(film: SwfFilm, batching: bool, complex: bool, variant := 0) -> Image:
	var node := Node2D.new()
	root.add_child(node)
	var assets := Assets.new(film)
	var compositor := SwfCompositor.new(node, assets)
	compositor.batching_enabled = batching
	var entries: Array = []
	var bitmap_ids: Array = film.images.keys()
	bitmap_ids.sort()
	for i: int in range(64):
		var matrix := Transform2D(0, Vector2(i % 8 * 48 + 2, i / 8 * 48 + 2))
		if complex:
			matrix = Transform2D(0.1 * variant, Vector2(0.9, -0.8), 0, matrix.origin + Vector2(0, 32))
		entries.append(entry(assets.primitives(bitmap_ids[i % bitmap_ids.size()], 0, matrix), matrix))
	if complex:
		var vertices := PackedVector2Array([Vector2(-8, -8), Vector2(64, -8), Vector2(64, 64), Vector2(-8, -8), Vector2(64, 64), Vector2(-8, 64)])
		for type: int in [65, 67, 64, 66, 0]:
			var primitives: Array = []
			var fill := {"type": type, "matrix": Transform2D.IDENTITY, "bitmap": 1} if type >= 64 else {"type": 0, "color": Color(0.1, 0.3, 1, 0.4)}
			# Repeat fills deliberately use an unpacked bitmap, as the importer does.
			if type in [64, 66] && film.images[1] is AtlasTexture:
				var atlas: AtlasTexture = film.images[1]
				film.images[100] = ImageTexture.create_from_image(atlas.get_image())
				fill.bitmap = 100
			assets.append_primitive(primitives, vertices, fill, 0)
			entries.append(entry(primitives, Transform2D(0, Vector2(type * 3, 360))))
		var mask_parts: Array = []
		assets.append_primitive(mask_parts, vertices, {"type": 0, "color": Color.WHITE}, 0)
		var filters: Array = []
		if variant % 2 == 1:
			filters = [{"type": 6, "matrix": PackedFloat32Array([1,0,0,0,0, 0,0.7,0,0,0, 0,0,1,0,0, 0,0,0,1,0])}]
		entries = [{"children": entries, "bounds": Rect2(0, 0, 512, 512), "background_bounds": Rect2(0, 0, 512, 512),
			"masks": [entry(mask_parts, Transform2D(Vector2(7, 0), Vector2(0, 7), Vector2(32, 32)), true)],
			"blend": 3 if variant >= 2 else 0, "filters": filters, "background": Color.TRANSPARENT}]
	compositor.render(entries, film.stage_rect, false, Color.TRANSPARENT)
	await RenderingServer.frame_post_draw
	await process_frame
	# Exercise retained commands, disappearing slots, then changed transforms/targets.
	compositor.render([], film.stage_rect, false, Color.TRANSPARENT)
	await RenderingServer.frame_post_draw
	await process_frame
	compositor.render(entries, film.stage_rect, false, Color.TRANSPARENT, Transform2D(0, Vector2(7, 3)))
	await RenderingServer.frame_post_draw
	await process_frame
	compositor.render(entries, film.stage_rect, false, Color.TRANSPARENT)
	await RenderingServer.frame_post_draw
	await process_frame
	compositor.render(entries, film.stage_rect, false, Color.TRANSPARENT)
	await RenderingServer.frame_post_draw
	var result := root.get_texture().get_image()
	compositor.release()
	node.free()
	film.images.erase(100)
	await process_frame
	return result

func compare(a: Image, b: Image, label: String) -> void:
	var aa := a.get_data()
	var bb := b.get_data()
	var maximum := 0
	var changed := 0
	for i: int in range(aa.size()):
		var delta := absi(int(aa[i]) - int(bb[i]))
		maximum = maxi(maximum, delta)
		if delta != 0: changed += 1
	print("PIXELS ", label, " max_delta=", maximum, " changed_channels=", changed)
	check(maximum <= 1, label)

func check_players(film: SwfFilm) -> void:
	var first := SwfSprite2D.new()
	var second := SwfSprite2D.new()
	for sprite: SwfSprite2D in [first, second]:
		sprite.swf_film = film
		sprite.audio_enabled = false
		root.add_child(sprite)
		sprite.pause()
	first.seek(0.1)
	second.seek(0.5)
	await process_frame
	check(first.current_frame != second.current_frame, "shared assets retain independent playheads")
	film.animation_library.animation_changed.emit(&"main")
	check(first._assets.static_meshes.is_empty(), "animation edits invalidate shared geometry")
	first.interpolate_frames = true
	first.seek(0.15)
	second.seek(0.75)
	await process_frame
	check(is_equal_approx(first.timeline_time, 0.15) && is_equal_approx(second.timeline_time, 0.75), "interpolation does not modify another player")
	var provider: RefCounted = first._assets
	film.emit_changed()
	check(provider.static_meshes.is_empty(), "film edits invalidate shared geometry")
	await process_frame
	check(first._assets == second._assets, "film edits restore shared resources")
	first.free()
	second.free()
	await process_frame

