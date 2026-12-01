@tool
extends RefCounted;

const Reader = preload("SwfReader.gd");
const Shapes = preload("SwfShapes.gd");
const Filters = preload("SwfFilters.gd");
const Timeline = preload("SwfTimeline.gd");

var fonts : Dictionary = {};
var next_glyph_id : int = -1;

func read_font(r : Reader, tag : int, film : SwfFilm) -> void :
	var id : int = r.u16();
	var count : int;
	var wide_offsets : bool = false;
	var wide_codes : bool = false;
	var has_layout : bool = false;
	var base : int;
	var offsets : PackedInt32Array = PackedInt32Array();
	var code_table : int;
	if (tag == 10) :
		if (r.remaining() == 0) :
			return;
		base = r.pos;
		var first : int = r.u16();
		count = first >> 1;
		if (count == 0) :
			return;
		offsets.append(first);
	else :
		var flags : int = r.u8();
		r.u8();
		r.bytes(r.u8());
		count = r.u16();
		base = r.pos;
		wide_offsets = (flags & 8) != 0;
		wide_codes = (flags & 4) != 0;
		has_layout = (flags & 128) != 0;
		if (count == 0) :
			return;
	if (count > r.remaining() / 2.0 + offsets.size()) :
		r.failed = true;
		return;
	while (offsets.size() < count) :
		offsets.append(r.u32() if wide_offsets else r.u16());
	code_table = r.data.size() - base if tag == 10 else (r.u32() if wide_offsets else r.u16());
	offsets.append(code_table);
	if (r.failed || offsets[0] < r.pos - base || code_table > r.data.size() - base) :
		r.failed = true;
		return;
	var glyphs : PackedInt32Array = PackedInt32Array();
	var resolution : float = 20.0 if tag == 75 else 1.0;
	for index in count :
		if (offsets[index] >= offsets[index + 1] || offsets[index] < 0 || offsets[index + 1] > code_table) :
			r.failed = true;
			return;
		var glyph_reader : Reader = Reader.new(r.data.slice(base + offsets[index], base + offsets[index + 1]));
		var shape : Dictionary = Shapes.glyph(glyph_reader, resolution);
		if (glyph_reader.failed) :
			r.failed = true;
			return;
		film.shapes[next_glyph_id] = shape;
		glyphs.append(next_glyph_id);
		next_glyph_id -= 1;
	var cmap : Dictionary = {};
	var advances : PackedFloat32Array = PackedFloat32Array();
	if (tag != 10) :
		r.pos = base + code_table;
		for i in count :
			cmap[r.u16() if wide_codes else r.u8()] = i;
		if (has_layout) :
			r.bytes(6);
			for i in count :
				advances.append(r.i16() / resolution);
	fonts[id] = {"glyphs": glyphs, "cmap": cmap, "advances": advances};

func read_font_info(r : Reader, tag : int) -> void :
	var id : int = r.u16();
	r.bytes(r.u8());
	var flags : int = r.u8();
	if (tag == 62) :
		r.u8();
	var font : Dictionary = fonts.get(id, {});
	if (font.is_empty()) :
		return;
	for i in font.glyphs.size() :
		var code : int = r.u16() if flags & 1 else r.u8();
		if (r.failed) :
			break;
		font.cmap[code] = i;

func read_text(r : Reader, tag : int, film : SwfFilm) -> void :
	var character : int = r.u16();
	var bounds : Rect2 = r.rect();
	if (tag == 37) :
		read_edit_text(r, film, character, bounds);
		return;
	var transform : Transform2D = r.matrix();
	var glyph_bits : int = r.u8();
	var advance_bits : int = r.u8();
	if (glyph_bits > 32 || advance_bits > 32) :
		r.failed = true;
		return;
	var pen : Vector2 = Vector2.ZERO;
	var tint : Color = Color.WHITE;
	var font : Dictionary = {};
	var scale : float = 0.0;
	var placements : Array = [];
	while (! r.failed) :
		var flags : int = r.u8();
		if (flags == 0) :
			break;
		if (flags & 8) :
			font = fonts.get(r.u16(), {});
		if (flags & 4) :
			tint = r.color(tag == 33);
		if (flags & 1) :
			pen.x = r.i16() / Reader.TWIPS;
		if (flags & 2) :
			pen.y = r.i16() / Reader.TWIPS;
		if (flags & 8) :
			scale = r.u16() / (1024.0 * Reader.TWIPS);
		for i in r.u8() :
			var glyph : int = r.ub(glyph_bits);
			var advance : float = r.sb(advance_bits) / Reader.TWIPS;
			push_glyph(placements, font, glyph, transform, pen, scale, tint);
			pen.x += advance;
		r.align_byte();
	film.static_symbols[character] = placements;

func read_edit_text(r : Reader, film : SwfFilm, character : int, bounds : Rect2) -> void :
	var flags : int = (r.u8() << 8) | r.u8();
	var font : Dictionary = fonts.get(r.u16(), {}) if flags & 256 else {};
	if (flags & 128) :
		r.string();
	var height : float = r.u16() / Reader.TWIPS if flags & 384 else 12.0;
	var tint : Color = r.color() if flags & 1024 else Color.BLACK;
	if (flags & 512) :
		r.u16();
	var leading : float = 0.0;
	var margin : float = 0.0;
	if (flags & 32) :
		r.u8();
		margin = r.u16() / Reader.TWIPS;
		r.bytes(4);
		leading = r.i16() / Reader.TWIPS;
	r.string();
	var placements : Array = [];
	var initial : String = r.string() if flags & 32768 else "";
	if (! initial.is_empty() && ! font.is_empty()) :
		var origin : Vector2 = bounds.position + Vector2(margin + 2.0, height + 2.0);
		var pen : Vector2 = origin;
		var scale : float = height / 1024.0;
		for index in initial.length() :
			var code : int = initial.unicode_at(index);
			if (code == 13 || code == 10) :
				pen = Vector2(origin.x, pen.y + height + leading);
				continue;
			var glyph : int = font.cmap.get(code, -1);
			if (glyph >= 0) :
				push_glyph(placements, font, glyph, Transform2D.IDENTITY, pen, scale, tint);
			pen.x += font.advances[glyph] * scale if glyph >= 0 && glyph < font.advances.size() else height * 0.5;
	film.static_symbols[character] = placements;

func push_glyph(placements : Array, font : Dictionary, glyph : int, transform : Transform2D,
		pos : Vector2, scale : float, tint : Color) -> void :
	if (font.is_empty() || glyph < 0 || glyph >= font.glyphs.size()) :
		return;
	var state : Dictionary = Timeline.DEFAULT.duplicate();
	state.character = font.glyphs[glyph];
	state.matrix = transform * Transform2D(0.0, Vector2.ONE * scale, 0.0, pos);
	state.multiply = tint;
	placements.append(state);

func read_button(r : Reader, tag : int, film : SwfFilm) -> void :
	var id : int = r.u16();
	var action_offset : int = 0;
	if (tag == 34) :
		r.u8();
		action_offset = r.u16();
	var states : Array[Dictionary] = [{}, {}, {}, {}];
	while (! r.failed) :
		var flags : int = r.u8();
		if (flags == 0) :
			break;
		var state : Dictionary = Timeline.DEFAULT.duplicate();
		state.character = r.u16();
		var depth : int = r.u16();
		state.matrix = r.matrix();
		if (tag == 34) :
			var colors : Array[Color] = r.color_transform(true);
			state.multiply = colors[0];
			state.add = colors[1];
			if (flags & 16) :
				state.filters = Filters.read(r);
			if (flags & 32) :
				state.blend = r.u8();
		for index : int in range(states.size()) :
			if ((flags & (1 << index)) != 0) :
				states[index][depth] = state;
	var placements : Array[Array] = [];
	for depths : Dictionary in states :
		var order : Array = depths.keys();
		order.sort();
		var parts : Array = [];
		for depth : int in order :
			parts.append(depths[depth]);
		placements.append(parts);
	film.buttons[id] = placements;
	film.static_symbols[id] = placements[0];
	var actions : Array[PackedByteArray] = [];
	if (tag == 7 && r.remaining() > 0) :
		actions.append(r.bytes(r.remaining()));
	elif (action_offset != 0) :
		while (r.remaining() >= 4 && !r.failed) :
			var length : int = r.u16();
			var conditions : int = r.u16();
			var bytes : PackedByteArray = r.bytes(r.remaining() if length == 0 else length - 4);
			if ((conditions & 8) != 0) :
				actions.append(bytes);
			if (length == 0) :
				break;
	if (!actions.is_empty()) :
		film.button_release_actions[id] = actions;

