@tool
extends RefCounted;

const Reader = preload("SwfReader.gd");

static func read(r : Reader) -> SwfFilterStack :
	var result : SwfFilterStack = SwfFilterStack.new();
	for i in r.u8() :
		var mode : int = r.u8();
		var filter : Dictionary = {"type": mode};
		match (mode) :
			0, 1, 2, 3, 4, 7 :
				if (mode == 4 || mode == 7) :
					var colors : PackedColorArray = PackedColorArray();
					var ratios : PackedFloat32Array = PackedFloat32Array();
					var count : int = r.u8();
					for j in count :
						colors.append(r.color());
					for j in count :
						ratios.append(r.u8() / 255.0);
					filter.colors = colors;
					filter.ratios = ratios;
				elif (mode != 1) :
					filter.color = r.color();
					if (mode == 3) :
						filter.highlight = r.color();
				filter.blur = Vector2(r.u32(), r.u32()) / 65536.0;
				if (mode in [0, 3, 4, 7]) :
					var angle : float = r.i32() / 65536.0;
					var distance : float = r.i32() / 65536.0;
					filter.offset = Vector2.from_angle(angle) * distance;
				if (mode != 1) :
					filter.strength = r.u16() / 256.0;
				var flags : int = r.u8();
				filter.passes = (flags >> 3) if mode == 1 else (flags & (15 if mode in [3, 4, 7] else 31));
				filter.inner = mode != 1 && (flags & 128) != 0;
				filter.knockout = mode != 1 && (flags & 64) != 0;
				filter.composite = mode == 1 || (flags & 32) != 0;
				filter.on_top = mode in [3, 4, 7] && (flags & 16) != 0;
			5 :
				var width : int = r.u8();
				var height : int = r.u8();
				filter.size = Vector2i(width, height);
				filter.divisor = r.f32();
				filter.bias = r.f32();
				var kernel : PackedFloat32Array = PackedFloat32Array();
				for j in width * height :
					kernel.append(r.f32());
					if (r.failed) :
						break;
				filter.kernel = kernel;
				filter.color = r.color();
				var flags : int = r.u8();
				filter.clamp_edge = (flags & 2) != 0;
				filter.preserve_alpha = (flags & 1) != 0;
			6 :
				var matrix : PackedFloat32Array = PackedFloat32Array();
				for j in 20 :
					matrix.append(r.f32());
				filter.matrix = matrix;
			_ :
				r.failed = true;
		if (r.failed) :
			break;
		result.entries.append(filter);
	return result;

