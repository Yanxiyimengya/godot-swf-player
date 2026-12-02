@tool
extends RefCounted;

const Reader = preload("SwfReader.gd");

static func read(r : Reader, tag : int) -> Dictionary :
	var bounds : Rect2 = r.rect();
	var morph : bool = tag == 46 || tag == 84;
	var alpha : bool = tag == 32 || tag == 83 || morph;
	var advanced : bool = tag == 83 || tag == 84;
	var winding : bool = false;
	if (morph) :
		bounds = bounds.merge(r.rect());
	if (advanced) :
		bounds = bounds.merge(r.rect());
		if (morph) :
			bounds = bounds.merge(r.rect());
		var flags : int = r.u8();
		winding = tag == 83 && (flags & 4) != 0;
	var end_edges : int = -1;
	if (morph) :
		var offset : int = r.u32();
		end_edges = r.pos + offset;
		if (end_edges > r.data.size()) :
			r.failed = true;
			return {};
	var fills : Array = [];
	var lines : Array = [];
	read_styles(r, fills, lines, alpha, advanced, morph, tag != 2);
	var start : Dictionary = edges(r, fills, lines, alpha, advanced, ! morph, tag != 2);
	var finish : PackedVector2Array = PackedVector2Array();
	if (morph && ! r.failed) :
		if (r.pos != end_edges) :
			r.failed = true;
			return {};
		var last : Dictionary = edges(r, [], [], true, advanced, false, true);
		finish = last.points;
		if (finish.size() != start.points.size()) :
			r.failed = true;
	var device_strokes : bool = false;
	var pixel_hint : bool = false;
	for style : Dictionary in lines :
		pixel_hint = pixel_hint || style.get("pixel_hint", false);
		device_strokes = device_strokes || style.width == 0.0 || style.get("end_width", -1.0) == 0.0 \
			|| style.get("no_h_scale", false) || style.get("no_v_scale", false);
	return {
		"bounds": bounds, "winding": winding, "fills": fills, "lines": lines,
		"points": start.points, "attributes": start.attributes, "end": finish,
		"device_strokes": device_strokes || pixel_hint, "pixel_hint": pixel_hint,
	};

static func glyph(r : Reader, unit : float) -> Dictionary :
	var records : Dictionary = edges(r, [], [], false, false, false, false, unit);
	return {"points": records.points, "attributes": records.attributes, "end": PackedVector2Array(),
		"fills": [{"type": 0, "color": Color.WHITE}], "lines": [], "winding": false};

static func style_count(r : Reader, extended : bool) -> int :
	var count : int = r.u8();
	return r.u16() if count == 255 && extended else count;

static func read_styles(r : Reader, fills : Array, lines : Array, alpha : bool, advanced : bool,
		morph : bool, extended : bool) -> void :
	for i in style_count(r, extended) :
		if (r.failed) :
			return;
		fills.append(fill(r, alpha, morph, advanced));
	for i in style_count(r, extended) :
		if (r.failed) :
			return;
		lines.append(line(r, alpha, advanced, morph));

static func fill(r : Reader, alpha : bool, morph : bool, advanced : bool) -> Dictionary :
	var type : int = r.u8();
	var style : Dictionary = {"type": type};
	match (type) :
		0 :
			style.color = r.color(alpha);
			if (morph) :
				style.end_color = r.color();
		16, 18, 19 :
			style.matrix = r.matrix();
			if (morph) :
				style.end_matrix = r.matrix();
			var flags : int = r.u8();
			style.spread = flags >> 6 if ! morph || advanced else 0;
			style.interpolation = (flags >> 4) & 3 if ! morph || advanced else 0;
			var count : int = flags & 15 if ! morph || advanced else flags;
			if (count > 15) :
				r.failed = true;
				return style;
			var offsets : PackedFloat32Array = PackedFloat32Array();
			var colors : PackedColorArray = PackedColorArray();
			var end_offsets : PackedFloat32Array = PackedFloat32Array();
			var end_colors : PackedColorArray = PackedColorArray();
			for i in count :
				offsets.append(r.u8() / 255.0);
				colors.append(r.color(alpha));
				if (morph) :
					end_offsets.append(r.u8() / 255.0);
					end_colors.append(r.color());
			style.offsets = offsets;
			style.colors = colors;
			if (morph) :
				style.end_offsets = end_offsets;
				style.end_colors = end_colors;
			if (type == 19) :
				style.focal = r.i16() / 256.0;
				if (morph) :
					style.end_focal = r.i16() / 256.0;
		64, 65, 66, 67 :
			style.bitmap = r.u16();
			var transform : Transform2D = r.matrix();
			style.matrix = Transform2D(transform.x / Reader.TWIPS, transform.y / Reader.TWIPS, transform.origin);
			if (morph) :
				var end : Transform2D = r.matrix();
				style.end_matrix = Transform2D(end.x / Reader.TWIPS, end.y / Reader.TWIPS, end.origin);
		_ :
			r.failed = true;
	return style;

static func line(r : Reader, alpha : bool, advanced : bool, morph : bool) -> Dictionary :
	var style : Dictionary = {"width": r.u16() / Reader.TWIPS};
	if (morph) :
		style.end_width = r.u16() / Reader.TWIPS;
	var filled : bool = false;
	if (advanced) :
		style.start_cap = r.ub(2);
		style.join = r.ub(2);
		filled = r.ub(1) != 0;
		style.no_h_scale = r.ub(1) != 0;
		style.no_v_scale = r.ub(1) != 0;
		style.pixel_hint = r.ub(1) != 0;
		r.ub(5);
		style.no_close = r.ub(1) != 0;
		style.end_cap = r.ub(2);
		if (style.join == 2) :
			style.miter = r.u16() / 256.0;
	if (filled) :
		style.fill = fill(r, true, morph, advanced);
	else :
		style.fill = {"type": 0, "color": r.color(alpha)};
		if (morph) :
			style.fill.end_color = r.color();
	return style;

static func edges(r : Reader, fills : Array, lines : Array, alpha : bool, advanced : bool,
		new_styles : bool, extended : bool, unit : float = Reader.TWIPS) -> Dictionary :
	var fill_bits : int = r.ub(4);
	var line_bits : int = r.ub(4);
	var fill_base : int = 0;
	var line_base : int = 0;
	var fill_left : int = 0;
	var fill_right : int = 0;
	var stroke : int = 0;
	var layer : int = 0;
	var cursor : Vector2i = Vector2i.ZERO;
	var new_path : bool = true;
	var points : PackedVector2Array = PackedVector2Array();
	var attributes : PackedInt32Array = PackedInt32Array();
	while (! r.failed) :
		if (r.ub(1) == 0) :
			var flags : int = r.ub(5);
			if (flags == 0) :
				break;
			if (flags & 1) :
				var n : int = r.ub(5);
				cursor = Vector2i(r.sb(n), r.sb(n));
				new_path = true;
			if (flags & 2) :
				fill_left = r.ub(fill_bits);
				fill_left += fill_base if fill_left != 0 else 0;
			if (flags & 4) :
				fill_right = r.ub(fill_bits);
				fill_right += fill_base if fill_right != 0 else 0;
			if (flags & 8) :
				stroke = r.ub(line_bits);
				stroke += line_base if stroke != 0 else 0;
				new_path = true;
			if (flags & 16) :
				if (! new_styles) :
					r.failed = true;
					break;
				r.align_byte();
				fill_base = fills.size();
				line_base = lines.size();
				read_styles(r, fills, lines, alpha, advanced, false, extended);
				fill_bits = r.ub(4);
				line_bits = r.ub(4);
				layer += 1;
				new_path = true;
			continue;
		var straight : bool = r.ub(1) != 0;
		var n : int = r.ub(4) + 2;
		var origin : Vector2 = Vector2(cursor) / unit;
		var control : Vector2;
		if (straight) :
			if (r.ub(1)) :
				cursor += Vector2i(r.sb(n), r.sb(n));
			elif (r.ub(1)) :
				cursor.y += r.sb(n);
			else :
				cursor.x += r.sb(n);
			control = origin.lerp(Vector2(cursor) / unit, 0.5);
		else :
			cursor += Vector2i(r.sb(n), r.sb(n));
			control = Vector2(cursor) / unit;
			cursor += Vector2i(r.sb(n), r.sb(n));
		points.append(origin);
		points.append(control);
		points.append(Vector2(cursor) / unit);
		attributes.append(fill_left);
		attributes.append(fill_right);
		attributes.append(stroke);
		attributes.append((layer << 1) | int(new_path));
		new_path = false;
	r.align_byte();
	return {"points": points, "attributes": attributes};

