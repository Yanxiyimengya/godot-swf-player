@tool
extends RefCounted;

const Reader = preload("SwfReader.gd");
const GIF = preload("SwfGIF.gd");
const MAX_PIXELS : int = 16777216;

# 统一 CPU 与着色器的舍入结果
static var _argb_table : PackedByteArray = _create_argb_table();

static func lossless(r : Reader, with_alpha : bool,
		batch : RefCounted = null, character : int = 0) -> Image :
	var format : int = r.u8();
	var width : int = r.u16();
	var height : int = r.u16();
	if (width == 0 || height == 0 || width * height > MAX_PIXELS) :
		return null;
	var palette_count : int = r.u8() + 1 if format == 3 else 0;
	var entry_size : int = 4 if with_alpha else 3;
	var row_bytes : int;
	match (format) :
		3: row_bytes = (width + 3) & ~3;
		4: row_bytes = (width * 2 + 3) & ~3;
		5: row_bytes = width * 4;
		_: return null;
	var palette_size : int = palette_count * entry_size;
	var expected : int = palette_size + row_bytes * height;
	var raw : PackedByteArray = r.bytes(r.remaining()).decompress(expected, FileAccess.COMPRESSION_DEFLATE);
	if (raw.size() != expected) :
		return null;
	if (format == 5 && with_alpha) :
		var size : Vector2i = Vector2i(width, height);
		if (batch != null && batch.enqueue(character, size, raw)) :
			return null;
		return argb_to_image(size, raw);
	var rgba : PackedByteArray = PackedByteArray();
	rgba.resize(width * height * 4);
	for y in height :
		var row : int = palette_size + y * row_bytes;
		for x in width :
			var dst : int = (y * width + x) * 4;
			match (format) :
				3 :
					var index : int = raw[row + x];
					if (index >= palette_count) :
						return null;
					var src : int = index * entry_size;
					put_color(rgba, dst, raw[src], raw[src + 1], raw[src + 2],
						raw[src + 3] if with_alpha else 255, with_alpha);
				4 :
					var value : int = raw.decode_u16(row + x * 2);
					put_color(rgba, dst, ((value >> 10) & 31) * 255 / 31.0,
						((value >> 5) & 31) * 255 / 31.0, (value & 31) * 255 / 31.0, 255, false);
				5 :
					var src : int = row + x * 4;
					put_color(rgba, dst, raw[src + 1], raw[src + 2], raw[src + 3],
						raw[src] if with_alpha else 255, with_alpha);
	return Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, rgba);

static func argb_table() -> PackedByteArray :
	return _argb_table;

static func _create_argb_table() -> PackedByteArray :
	var table : PackedByteArray = PackedByteArray();
	table.resize(256 * 256);
	for alpha : int in 256 :
		var scale : float = 255.0 / alpha if alpha != 0 else 1.0;
		for channel : int in 256 :
			table[alpha * 256 + channel] = mini(255, roundi(channel * scale));
	return table;

static func argb_to_image(size : Vector2i, raw : PackedByteArray) -> Image :
	var rgba : PackedByteArray = PackedByteArray();
	rgba.resize(raw.size());
	var table : PackedByteArray = _argb_table;
	for byte : int in range(0, raw.size(), 4) :
		var alpha : int = raw[byte];
		var offset : int = alpha << 8;
		rgba[byte] = table[offset + raw[byte + 1]];
		rgba[byte + 1] = table[offset + raw[byte + 2]];
		rgba[byte + 2] = table[offset + raw[byte + 3]];
		rgba[byte + 3] = alpha;
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, rgba);

static func jpeg(r : Reader, tag : int, tables : PackedByteArray) -> Image :
	var alpha : PackedByteArray = PackedByteArray();
	var payload : PackedByteArray;
	if (tag == 35 || tag == 90) :
		var offset : int = r.u32();
		if (tag == 90) :
			r.u16(); # 去块滤波强度
		payload = r.bytes(offset);
		alpha = r.bytes(r.remaining());
	else :
		payload = r.bytes(r.remaining());
	if (payload.size() < 4) :
		return null;
	var image : Image = Image.new();
	if (payload[0] == 0x89 && payload[1] == 0x50) :
		return image if image.load_png_from_buffer(payload) == OK else null;
	if (payload[0] == 0x47 && payload[1] == 0x49) :
		return GIF.decode(payload);
	if (payload.decode_u32(0) == 0xd8ffd9ff) :
		payload = payload.slice(2);
	if (tag == 6 && tables.size() >= 4 && payload.size() >= 2) :
		payload = tables.slice(0, tables.size() - 2) + payload.slice(2);
	if (image.load_jpg_from_buffer(payload) != OK) :
		return null;
	if (alpha.is_empty()) :
		return image;
	var size : Vector2i = image.get_size();
	var pixels : int = size.x * size.y;
	if (pixels > MAX_PIXELS) :
		return null;
	var values : PackedByteArray = alpha.decompress(pixels, FileAccess.COMPRESSION_DEFLATE);
	if (values.size() != pixels) :
		return null;
	image.convert(Image.FORMAT_RGBA8);
	var rgba : PackedByteArray = image.get_data();
	for i in pixels :
		var src : int = i * 4;
		put_color(rgba, src, rgba[src], rgba[src + 1], rgba[src + 2], values[i], true);
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, rgba);

static func put_color(out : PackedByteArray, dst : int, red : int, green : int, blue : int,
		alpha : int, premultiplied : bool) -> void :
	var scale : float = 255.0 / alpha if premultiplied && alpha != 0 else 1.0;
	out[dst] = mini(255, roundi(red * scale));
	out[dst + 1] = mini(255, roundi(green * scale));
	out[dst + 2] = mini(255, roundi(blue * scale));
	out[dst + 3] = alpha;
