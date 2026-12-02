@tool
extends RefCounted

## Import-only atlas. Keep repeat fills separate and bound padding/wasted space.
static func pack(film: SwfFilm) -> void:
	var repeated: Dictionary = {}
	for shape: Dictionary in film.shapes.values():
		var fills: Array = shape.fills.duplicate()
		for line: Dictionary in shape.lines:
			fills.append(line.fill)
		for fill: Dictionary in fills:
			if int(fill.type) in [64, 66]:
				repeated[fill.bitmap] = true
	var ids: Array = []
	var pixels := 0
	var source_bytes := 0
	var sources: Dictionary = {}
	for id: int in film.images:
		var texture: Texture2D = film.images[id]
		if !repeated.has(id) && !(texture is AtlasTexture) && maxi(texture.get_width(), texture.get_height()) <= 512:
			if ids.size() >= 256 || pixels + texture.get_width() * texture.get_height() > 2048 * 2048:
				return
			var image: Image = texture.get_image()
			if image == null || image.is_empty():
				continue
			ids.append(id)
			pixels += texture.get_width() * texture.get_height()
			source_bytes += image.get_data_size()
			sources[id] = image
	if ids.size() < 2 || ids.size() > 256 || pixels > 2048 * 2048:
		return
	ids.sort_custom(func(a: int, b: int) -> bool:
		var ah: int = film.images[a].get_height()
		var bh: int = film.images[b].get_height()
		return ah > bh if ah != bh else a < b)
	var best: Dictionary = {}
	var best_size := Vector2i.ZERO
	var best_area := 2147483647
	for width: int in [128, 256, 512, 1024, 2048]:
		var cursor := Vector2i.ZERO
		var row := 0
		var used_width := 0
		var rects: Dictionary = {}
		for id: int in ids:
			var size := Vector2i(film.images[id].get_size()) + Vector2i(2, 2)
			if size.x > width:
				rects.clear()
				break
			if cursor.x + size.x > width:
				cursor = Vector2i(0, cursor.y + row)
				row = 0
			rects[id] = Rect2i(cursor + Vector2i.ONE, size - Vector2i(2, 2))
			cursor.x += size.x
			used_width = maxi(used_width, cursor.x)
			row = maxi(row, size.y)
		var size := Vector2i(used_width, cursor.y + row)
		if !rects.is_empty() && size.y <= 2048 && size.x * size.y < best_area:
			best = rects
			best_size = size
			best_area = size.x * size.y
	if best.is_empty() || best_area * 4 > source_bytes * 1.25:
		return
	var atlas := Image.create_empty(best_size.x, best_size.y, false, Image.FORMAT_RGBA8)
	for id: int in ids:
		var image: Image = sources[id]
		image.convert(Image.FORMAT_RGBA8)
		var rect: Rect2i = best[id]
		# Edge extrusion preserves clamp-to-edge filtering, including transparent RGB.
		atlas.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), rect.position)
		for x: int in range(-1, rect.size.x + 1):
			atlas.set_pixelv(rect.position + Vector2i(x, -1), image.get_pixel(clampi(x, 0, rect.size.x - 1), 0))
			atlas.set_pixelv(rect.position + Vector2i(x, rect.size.y), image.get_pixel(clampi(x, 0, rect.size.x - 1), rect.size.y - 1))
		for y: int in range(rect.size.y):
			atlas.set_pixelv(rect.position + Vector2i(-1, y), image.get_pixel(0, y))
			atlas.set_pixelv(rect.position + Vector2i(rect.size.x, y), image.get_pixel(rect.size.x - 1, y))
	var texture := ImageTexture.create_from_image(atlas)
	for id: int in ids:
		var region := AtlasTexture.new()
		region.atlas = texture
		region.region = Rect2(best[id])
		region.filter_clip = true
		film.images[id] = region
