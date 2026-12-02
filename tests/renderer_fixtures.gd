extends RefCounted

const Timeline = preload("../addons/swf_player/swf_phaser/SwfTimeline.gd")

## 16 independent RGBA bitmaps; sequence changes every animation tick.
static func movie(sequence: bool = true, bitmap_count: int = 16) -> SwfFilm:
	var film := SwfFilm.new()
	film.frame_rate = 30
	film.stage_rect = Rect2(0, 0, 256, 256)
	film.animation_library = AnimationLibrary.new()
	for id: int in range(1, bitmap_count + 1):
		var image := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
		for y: int in range(32):
			for x: int in range(32):
				image.set_pixel(x, y, Color(float((x * 7 + id * 31) % 256) / 255, float((y * 9 + id * 13) % 256) / 255,
					float(id) / 16, float((x + y) % 8) / 7))
		film.images[id] = ImageTexture.create_from_image(image)
	var timeline := Timeline.new()
	for frame: int in range(32):
		for index: int in range(64):
			timeline.place(index + 1, {"character": (index + frame if sequence else index) % bitmap_count + 1,
				"matrix": Transform2D(0, Vector2(index % 8 * 32, index / 8 * 32))}, false)
		timeline.show_frame()
	film.total_frame = 32
	film.animation_library.add_animation("main", timeline.animation(30, "main", 32))
	return film
