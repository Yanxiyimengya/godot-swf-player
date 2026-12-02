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
	var sizes: Dictionary = {}
	for id: int in ids:
		sizes[id] = Vector2i(film.images[id].get_size()) + Vector2i(2, 2)
	var layout := _find_layout(sizes, mini(2048 * 2048, floori(source_bytes * 1.25 / 4.0)))
	if layout.is_empty():
		return
	var best: Dictionary = layout.rects
	var best_size: Vector2i = layout.size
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

## Deterministic MaxRects search, without rotation to preserve existing UVs.
## Try different bin widths, input orders and fit scores; retain the shelf result
## as a fallback so an already accepted atlas never becomes larger.
static func _find_layout(sizes: Dictionary, area_limit: int) -> Dictionary:
	var area := 0
	var minimum_width := 0
	var minimum_height := 0
	for size: Vector2i in sizes.values():
		area += size.x * size.y
		minimum_width = maxi(minimum_width, size.x)
		minimum_height = maxi(minimum_height, size.y)
	if sizes.is_empty() || area > area_limit || maxi(minimum_width, minimum_height) > 2048:
		return {}
	var ids: Array = sizes.keys()
	var best: Dictionary = {}
	var best_area := area_limit + 1
	var widths: Array[int] = []
	for width: int in [128, 256, 512, 1024, 2048]:
		if width >= minimum_width:
			widths.append(width)
	ids.sort_custom(func(a: int, b: int) -> bool:
		return sizes[a].y > sizes[b].y if sizes[a].y != sizes[b].y else a < b)
	for width: int in widths:
		var shelf := _shelf(ids, sizes, width)
		if !shelf.is_empty():
			var extent: Vector2i = shelf.size
			if extent.y <= 2048 && extent.x * extent.y < best_area:
				best = shelf
				best_area = extent.x * extent.y
	var side := sqrt(float(area))
	var factors: Array = [0.5, 0.625, 0.75, 0.875, 1.0, 1.125, 1.25, 1.5, 1.75, 2.0] if ids.size() <= 64 else [0.75, 1.0, 1.5]
	for factor: float in factors:
		var width := clampi(ceili(side * factor / 4.0) * 4, minimum_width, 2048)
		if !widths.has(width):
			widths.append(width)
	widths.sort()
	for order: int in range(2 if ids.size() <= 64 else 1):
		ids.sort_custom(func(a: int, b: int) -> bool:
			var aa: Vector2i = sizes[a]
			var bb: Vector2i = sizes[b]
			var sa: int = aa.x * aa.y if order == 0 else maxi(aa.x, aa.y)
			var sb: int = bb.x * bb.y if order == 0 else maxi(bb.x, bb.y)
			return sa > sb if sa != sb else a < b)
		for heuristic: int in range(2):
			for width: int in widths:
				@warning_ignore("integer_division")
				var height := mini(2048, (best_area - 1) / width)
				if height < minimum_height || width * height < area:
					continue
				var result := _max_rects(ids, sizes, Vector2i(width, height), heuristic)
				if result.is_empty():
					continue
				var extent: Vector2i = result.size
				var used := extent.x * extent.y
				if used < best_area:
					best = result
					best_area = used
	return best

static func _shelf(ids: Array, sizes: Dictionary, width: int) -> Dictionary:
	var cursor := Vector2i.ZERO
	var row := 0
	var extent := Vector2i.ZERO
	var rects: Dictionary = {}
	for id: int in ids:
		var size: Vector2i = sizes[id]
		if size.x > width:
			return {}
		if cursor.x + size.x > width:
			cursor = Vector2i(0, cursor.y + row)
			row = 0
		rects[id] = Rect2i(cursor + Vector2i.ONE, size - Vector2i(2, 2))
		cursor.x += size.x
		row = maxi(row, size.y)
		extent = Vector2i(maxi(extent.x, cursor.x), cursor.y + row)
	return {"rects": rects, "size": extent}

static func _max_rects(ids: Array, sizes: Dictionary, bin_size: Vector2i, heuristic: int) -> Dictionary:
	var free: Array[Rect2i] = [Rect2i(Vector2i.ZERO, bin_size)]
	var rects: Dictionary = {}
	var extent := Vector2i.ZERO
	var comparisons := 0
	for id: int in ids:
		var size: Vector2i = sizes[id]
		var choice := Rect2i()
		var score := Vector2i(2147483647, 2147483647)
		for region: Rect2i in free:
			if size.x > region.size.x || size.y > region.size.y:
				continue
			var space := region.size - size
			var short_side := mini(space.x, space.y)
			var primary := short_side if heuristic == 0 else region.size.x * region.size.y - size.x * size.y
			var secondary := maxi(space.x, space.y) if heuristic == 0 else short_side
			if primary < score.x || (primary == score.x && secondary < score.y):
				choice = Rect2i(region.position, size)
				score = Vector2i(primary, secondary)
		if !choice.has_area():
			return {}
		rects[id] = Rect2i(choice.position + Vector2i.ONE, size - Vector2i(2, 2))
		extent = Vector2i(maxi(extent.x, choice.end.x), maxi(extent.y, choice.end.y))
		var split: Array[Rect2i] = []
		for region: Rect2i in free:
			if !region.intersects(choice):
				split.append(region)
				continue
			if choice.position.x > region.position.x:
				split.append(Rect2i(region.position, Vector2i(choice.position.x - region.position.x, region.size.y)))
			if choice.end.x < region.end.x:
				split.append(Rect2i(Vector2i(choice.end.x, region.position.y), Vector2i(region.end.x - choice.end.x, region.size.y)))
			if choice.position.y > region.position.y:
				split.append(Rect2i(region.position, Vector2i(region.size.x, choice.position.y - region.position.y)))
			if choice.end.y < region.end.y:
				split.append(Rect2i(Vector2i(region.position.x, choice.end.y), Vector2i(region.size.x, region.end.y - choice.end.y)))
		free = []
		for i: int in range(split.size()):
			var contained := false
			for j: int in range(split.size()):
				# Bound pathological searches in GDScript; other candidates and the
				# shelf fallback remain available when a fragmented attempt is costly.
				comparisons += 1
				if comparisons > 200000:
					return {}
				if i != j && split[j].encloses(split[i]) && (split[j] != split[i] || j < i):
					contained = true
					break
			if !contained:
				free.append(split[i])
	return {"rects": rects, "size": extent}
