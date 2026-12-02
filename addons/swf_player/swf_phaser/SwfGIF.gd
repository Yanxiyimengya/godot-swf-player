@tool
extends RefCounted;

const Reader = preload("SwfReader.gd");
const MAX_PIXELS : int = 16777216;

static func decode(data : PackedByteArray) -> Image :
	var r : Reader = Reader.new(data);
	r.bytes(6);
	var width : int = r.u16();
	var height : int = r.u16();
	var flags : int = r.u8();
	r.bytes(2);
	if (width == 0 || height == 0 || width * height > MAX_PIXELS) :
		return null;
	var global_palette : PackedByteArray = r.bytes(3 << ((flags & 7) + 1)) if flags & 128 else PackedByteArray();
	var transparent : int = -1;
	while (r.remaining() > 0 && ! r.failed) :
		var marker : int = r.u8();
		if (marker == 0x21) :
			var extension : int = r.u8();
			if (extension == 0xf9) :
				var control : PackedByteArray = r.bytes(r.u8());
				if (control.size() != 4 || r.u8() != 0) :
					return null;
				transparent = control[3] if control[0] & 1 else -1;
			else :
				while (! r.failed) :
					var size : int = r.u8();
					if (size == 0) :
						break;
					r.bytes(size);
			continue;
		if (marker != 0x2c) :
			return null;
		var left : int = r.u16();
		var top : int = r.u16();
		var w : int = r.u16();
		var h : int = r.u16();
		flags = r.u8();
		if (w == 0 || h == 0 || left + w > width || top + h > height) :
			return null;
		var palette : PackedByteArray = r.bytes(3 << ((flags & 7) + 1)) if flags & 128 else global_palette;
		var minimum : int = r.u8();
		var compressed : PackedByteArray = PackedByteArray();
		while (! r.failed) :
			var size : int = r.u8();
			if (size == 0) :
				break;
			compressed.append_array(r.bytes(size));
		if (r.failed || minimum < 2 || minimum > 8) :
			return null;
		var indices : PackedByteArray = expand(compressed, minimum, w * h);
		if (indices.is_empty()) :
			return null;
		var colors : PackedByteArray = PackedByteArray();
		colors.resize(width * height * 4);
		var rows : PackedInt32Array = PackedInt32Array();
		if (flags & 64) :
			for pass_info : Vector2i in [Vector2i(0, 8), Vector2i(4, 8), Vector2i(2, 4), Vector2i(1, 2)] :
				for row in range(pass_info.x, h, pass_info.y) :
					rows.append(row);
		else :
			for row in h :
				rows.append(row);
		for y in h :
			for x in w :
				var index : int = indices[y * w + x];
				if (index == transparent) :
					continue;
				if (index * 3 + 2 >= palette.size()) :
					return null;
				var target : int = ((rows[y] + top) * width + left + x) * 4;
				colors[target] = palette[index * 3];
				colors[target + 1] = palette[index * 3 + 1];
				colors[target + 2] = palette[index * 3 + 2];
				colors[target + 3] = 255;
		return Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, colors);
	return null;

static func expand(data : PackedByteArray, minimum : int, count : int) -> PackedByteArray :
	var clear_code : int = 1 << minimum;
	var end_code : int = clear_code + 1;
	var table_size : int = end_code + 1;
	var code_size : int = minimum + 1;
	var prefix : PackedInt32Array = PackedInt32Array();
	var suffix : PackedByteArray = PackedByteArray();
	prefix.resize(4096);
	suffix.resize(4096);
	var output : PackedByteArray = PackedByteArray();
	output.resize(count);
	var bit_pos : int = 0;
	var position : int = 0;
	var previous : int = -1;
	var stack : PackedByteArray = PackedByteArray();
	while (bit_pos + code_size <= data.size() * 8) :
		var code : int = 0;
		for i in code_size :
			code |= ((data[bit_pos >> 3] >> (bit_pos & 7)) & 1) << i;
			bit_pos += 1;
		if (code == clear_code) :
			table_size = end_code + 1;
			code_size = minimum + 1;
			previous = -1;
			continue;
		if (code == end_code) :
			return output if position == count else PackedByteArray();
		if (code > table_size || (code == table_size && previous < 0)) :
			break;
		var index : int = code if code < table_size else previous;
		stack.clear();
		while (index >= clear_code) :
			stack.append(suffix[index]);
			index = prefix[index];
		if (position + stack.size() + 1 + int(code == table_size) > count) :
			break;
		output[position] = index;
		position += 1;
		for i in range(stack.size() - 1, -1, -1) :
			output[position] = stack[i];
			position += 1;
		if (code == table_size) :
			output[position] = index;
			position += 1;
		if (previous >= 0 && table_size < 4096) :
			prefix[table_size] = previous;
			suffix[table_size] = index;
			table_size += 1;
			if (table_size == (1 << code_size) && code_size < 12) :
				code_size += 1;
		previous = code;
	return PackedByteArray();
