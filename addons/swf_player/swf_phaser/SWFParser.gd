@tool
class_name SwfParser extends RefCounted;

const Reader = preload("SwfReader.gd");
const Timeline = preload("SwfTimeline.gd");
const Shapes = preload("SwfShapes.gd");
const Bitmaps = preload("SwfBitmaps.gd");
const BitmapBatch = preload("SwfBitmapBatch.gd");
const LZMA = preload("SwfLZMA.gd");
const Filters = preload("SwfFilters.gd");
const StaticSymbols = preload("SwfStaticSymbols.gd");
const Sound = preload("SwfSound.gd");
const SoundStream = preload("SwfSoundStream.gd");
const MAX_FILE_SIZE : int = 128 * 1024 * 1024;

var film : SwfFilm;
var jpeg_tables : PackedByteArray = PackedByteArray();
var unhandled : Dictionary = {};
var static_symbols : StaticSymbols = StaticSymbols.new();
var next_stream_sound : int = -1;
var bitmap_batch : BitmapBatch;

static func parse(data : PackedByteArray, use_bitmap_gpu : bool = false) -> Variant :
	return SwfParser.new().decode(data, use_bitmap_gpu);

func decode(data : PackedByteArray, use_bitmap_gpu : bool = false) -> Variant :
	if (data.size() < 8) :
		return ERR_FILE_CORRUPT;
	var size : int = data.decode_u32(4);
	if (size < 13 || size > MAX_FILE_SIZE) :
		return ERR_FILE_CORRUPT;
	var signature : String = data.slice(0, 3).get_string_from_ascii();
	var body : PackedByteArray;
	match (signature) :
		"FWS": body = data.slice(8, size);
		"CWS": body = data.slice(8).decompress(size - 8, FileAccess.COMPRESSION_DEFLATE);
		"ZWS": body = LZMA.decompress(data, size - 8);
		_: return ERR_FILE_UNRECOGNIZED;
	if (body.size() != size - 8) :
		return ERR_FILE_CORRUPT;
	var r : Reader = Reader.new(body);
	film = SwfFilm.new();
	film.version = data[3];
	film.is_compression = signature != "FWS";
	film.stage_rect = r.rect();
	film.frame_rate = r.u16() / 256.0;
	var count : int = r.u16();
	if (r.failed || film.frame_rate <= 0.0 || ! film.stage_rect.has_area()) :
		return ERR_FILE_CORRUPT;
	film.animation_library = AnimationLibrary.new();
	if (use_bitmap_gpu && OS.get_thread_caller_id() == OS.get_main_thread_id()
			&& ! RenderingServer.get_video_adapter_name().is_empty()) :
		bitmap_batch = BitmapBatch.new(film.images);
	var root : Animation = read_timeline(r, 0, count, 0);
	if (bitmap_batch != null) :
		if (root != null && ! r.failed) :
			bitmap_batch.flush();
		bitmap_batch.release();
		bitmap_batch = null;
	if (root == null || r.failed) :
		return ERR_FILE_CORRUPT;
	film.total_frame = maxi(1, roundi(root.length * film.frame_rate));
	film.unsupported_tags = PackedInt32Array(unhandled.keys());
	film.unsupported_tags.sort();
	return film;

func read_bitmap(item : Reader, tag : int) -> void :
	var character : int = item.u16();
	if (bitmap_batch != null && bitmap_batch.has_pending(character)) :
		bitmap_batch.flush();
	var image : Image;
	if (tag == 20 || tag == 36) :
		image = Bitmaps.lossless(item, tag == 36, bitmap_batch, character);
		if (image == null && bitmap_batch != null && bitmap_batch.has_pending(character)) :
			return;
	else :
		image = Bitmaps.jpeg(item, tag, jpeg_tables);
	if (image != null) :
		film.images[character] = ImageTexture.create_from_image(image);
	else :
		unhandled[tag] = true;

func read_timeline(r : Reader, id : int, count : int, nesting : int) -> Animation :
	if (nesting > 32) :
		r.failed = true;
		return null;
	var timeline : Timeline = Timeline.new();
	var commands : Array[Dictionary] = [];
	var stream : SoundStream;
	var ended : bool = false;
	while (r.remaining() >= 2 && ! r.failed) :
		var header : int = r.u16();
		var tag : int = header >> 6;
		var length : int = header & 63;
		if (length == 63) :
			length = r.u32();
		var bytes : PackedByteArray = r.bytes(length);
		if (r.failed) :
			break;
		if (tag == 0) :
			ended = true;
			break;
		var item : Reader = Reader.new(bytes);
		match (tag) :
			1 :
				timeline.show_frame();
			2, 22, 32, 46, 83, 84 :
				var character : int = item.u16();
				film.shapes[character] = Shapes.read(item, tag);
			4, 26, 70, 94 :
				read_placement(item, timeline, tag, commands);
			5 :
				var character : int = item.u16();
				var depth : int = item.u16();
				commands.append({"frame": timeline.frame, "tag": tag, "depth": depth, "character": character});
				timeline.remove(depth, character);
			28 :
				var depth : int = item.u16();
				commands.append({"frame": timeline.frame, "tag": tag, "depth": depth, "character": 0});
				timeline.remove(depth);
			6, 20, 21, 35, 36, 90 :
				read_bitmap(item, tag);
			8 :
				jpeg_tables = bytes;
			9 :
				if (nesting == 0) :
					film.background_color = item.color(false);
			14 :
				var character : int = item.u16();
				var sound : Dictionary = Sound.decode(item);
				if (sound.is_empty()) :
					unhandled[tag] = true;
				else :
					film.sounds[character] = sound;
			15, 89 :
				var sound_id : Variant = item.u16() if tag == 15 else item.string();
				var event : Dictionary = Sound.event(item);
				event.id = sound_id;
				timeline.add_sound(timeline.frame, event);
			18, 45 :
				finish_stream(stream, timeline);
				stream = SoundStream.new(item);
			19 :
				if (stream == null) :
					unhandled[tag] = true;
				else :
					stream.append(item, timeline.frame);
			10, 48, 75 :
				static_symbols.read_font(item, tag, film);
			13, 62 :
				static_symbols.read_font_info(item, tag);
			11, 33, 37 :
				static_symbols.read_text(item, tag, film);
			7, 34 :
				static_symbols.read_button(item, tag, film);
			39 :
				var character : int = item.u16();
				var frames : int = item.u16();
				read_timeline(item, character, frames, nesting + 1);
			43 :
				timeline.labels[item.string()] = timeline.frame;
			56, 76 :
				for i in item.u16() :
					var character : int = item.u16();
					var name : String = item.string();
					if (item.failed) :
						break;
					film.symbols[name] = character;
					if (tag == 76) :
						film.symbol_classes[name] = character;
					else :
						film.exported_symbols[name] = character;
			57, 71 :
				var url : String = item.string();
				if (tag == 71) :
					item.u16();
				var symbols : Dictionary[int, String] = {};
				for index : int in range(item.u16()) :
					var character : int = item.u16();
					symbols[character] = item.string();
					if (item.failed) :
						break;
				film.imported_symbols.append({"url": url, "symbols": symbols});
			59 :
				var character : int = item.u16();
				film.init_actions[character] = item.bytes(item.remaining());
			87 :
				var character : int = item.u16();
				item.u32();
				film.binary_data[character] = item.bytes(item.remaining());
			86 :
				read_scene_labels(item, timeline);
			12 :
				if (! film.frame_actions.has(id)) :
					film.frame_actions[id] = {};
				var actions : Dictionary = film.frame_actions[id];
				if (! actions.has(timeline.frame)) :
					actions[timeline.frame] = [];
				actions[timeline.frame].append(bytes);
				commands.append({"frame": timeline.frame, "tag": tag, "bytes": bytes});
			69 :
				film.uses_avm2 = (item.u32() & 8) != 0;
			72, 82 :
				film.abc_blocks.append(bytes);
				film.abc_tag_codes.append(tag);
			78 :
				var character : int = item.u16();
				film.scaling_grids[character] = item.rect();
			24, 41, 58, 63, 64, 65, 66, 73, 74, 77, 88, 93 :
				pass;
			_ :
				unhandled[tag] = true;
		if (item.failed) :
			push_warning("Malformed SWF tag %d in timeline %d." % [tag, id]);
			r.failed = true;
			return null;
	if (! ended || r.failed) :
		r.failed = true;
		return null;
	var name : String = "main" if id == 0 else "sprite_%d" % id;
	finish_stream(stream, timeline);
	if (!commands.is_empty()) :
		film.frame_commands[id] = commands;
	var clip : Animation = timeline.animation(film.frame_rate, name, count);
	if (! film.animation_library.has_animation(name)) :
		film.animation_library.add_animation(name, clip);
	return clip;

func finish_stream(stream : SoundStream, timeline : Timeline) -> void :
	if (stream == null || stream.frame < 0) :
		return;
	var sound : Dictionary = stream.finish();
	if (sound.is_empty()) :
		unhandled[19] = true;
		return;
	film.sounds[next_stream_sound] = sound;
	timeline.add_sound(stream.frame, {"id": next_stream_sound, "streaming": true});
	next_stream_sound -= 1;

func read_scene_labels(r : Reader, timeline : Timeline) -> void :
	for kind in 2 :
		var count : int = r.vu32();
		if (count > r.remaining()) :
			r.failed = true;
			return;
		for i in count :
			var frame : int = r.vu32();
			var name : String = r.string();
			if (r.failed) :
				return;
			timeline.labels[name] = frame;

func read_placement(r : Reader, timeline : Timeline, tag : int, commands : Array[Dictionary]) -> void :
	if (tag == 4) :
		var character : int = r.u16();
		var depth : int = r.u16();
		var data : Dictionary = {"character": character, "matrix": r.matrix()};
		if (r.remaining() > 0) :
			var transform : Array[Color] = r.color_transform(false);
			data.multiply = transform[0];
			data.add = transform[1];
		commands.append({"frame": timeline.frame, "tag": tag, "depth": depth, "properties": data, "move": false});
		timeline.place(depth, data, false);
		return;
	var flags : int = r.u8();
	var extra : int = r.u8() if tag != 26 else 0;
	var depth : int = r.u16();
	var data : Dictionary = {};
	if (extra & 8) || ((extra & 16) && ! (flags & 2)) :
		var class_name_ref : String = r.string();
		data.linkage_class = class_name_ref;
		if (! (flags & 2) && film.symbols.has(class_name_ref)) :
			data.character = film.symbols[class_name_ref];
	if (flags & 2) :
		data.character = r.u16();
	if (flags & 4) :
		data.matrix = r.matrix();
	if (flags & 8) :
		var transform : Array[Color] = r.color_transform(true);
		data.multiply = transform[0];
		data.add = transform[1];
	if (flags & 16) :
		data.ratio = r.u16();
	if (flags & 32) :
		data.instance_name = r.string();
	if (flags & 64) :
		data.clip_depth = r.u16();
	if (extra & 1) :
		data.filters = Filters.read(r);
	if (extra & 2) :
		data.blend = r.u8();
	if (extra & 4 && r.remaining() > 0) :
		r.u8(); # 由渲染器决定是否离屏合成
	if (extra & 32) :
		data.visible = r.u8() != 0;
	if (extra & 64) :
		data.opaque_background = r.color();
	var move : bool = (flags & 1) != 0;
	commands.append({"frame": timeline.frame, "tag": tag, "depth": depth, "properties": data, "move": move});
	timeline.place(depth, data, move);
