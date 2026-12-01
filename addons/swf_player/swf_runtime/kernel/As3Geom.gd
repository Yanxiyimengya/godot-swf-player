@tool
class_name As3Geom extends RefCounted;

## Flash geometry & filter built-in classes: Point, Rectangle, Matrix, ColorTransform, BlurFilter, GlowFilter.

class As3Point extends As3Object:
	var f_x : float = 0.0;
	var f_y : float = 0.0;

	func _init(x : float = 0.0, y : float = 0.0) -> void :
		f_x = x;
		f_y = y;

	func _as3_class_name() -> String :
		return "flash.geom.Point";

	func _gc_can_cycle() -> bool :
		return false;

	func _g_length() -> float :
		return sqrt(f_x * f_x + f_y * f_y);

	func m_clone() -> As3Point :
		return As3Point.new(f_x, f_y);

	func m_offset(dx : float, dy : float) -> void :
		f_x += dx;
		f_y += dy;

	func m_add(v : As3Point) -> As3Point :
		return As3Point.new(f_x + v.f_x, f_y + v.f_y);

	func m_subtract(v : As3Point) -> As3Point :
		return As3Point.new(f_x - v.f_x, f_y - v.f_y);

	func m_equals(v : As3Point) -> bool :
		return v != null && f_x == v.f_x && f_y == v.f_y;

	func m_normalize(thickness : float) -> void :
		var len : float = sqrt(f_x * f_x + f_y * f_y);
		if (len > 0.0) :
			var s : float = thickness / len;
			f_x *= s;
			f_y *= s;

	func m_setTo(xa : float, ya : float) -> void :
		f_x = xa;
		f_y = ya;

	func m_copyFrom(source : As3Point) -> void :
		if (source != null) :
			f_x = source.f_x;
			f_y = source.f_y;

	static func s_distance(pt1 : As3Point, pt2 : As3Point) -> float :
		if (pt1 == null || pt2 == null) :
			return 0.0;
		return Vector2(pt1.f_x, pt1.f_y).distance_to(Vector2(pt2.f_x, pt2.f_y));

	static func s_interpolate(pt1 : As3Point, pt2 : As3Point, f : float) -> As3Point :
		if (pt1 == null || pt2 == null) :
			return As3Point.new();
		return As3Point.new(pt2.f_x + f * (pt1.f_x - pt2.f_x), pt2.f_y + f * (pt1.f_y - pt2.f_y));

	static func s_polar(length : float, angle : float) -> As3Point :
		return As3Point.new(length * cos(angle), length * sin(angle));

	func _as3_to_string() -> String :
		return "(x=%s, y=%s)" % [As3Rt.to_str(f_x), As3Rt.to_str(f_y)];

	func _as3_get(key : Variant) -> Variant :
		match key :
			"x": profile_gets += 1; return f_x;
			"y": profile_gets += 1; return f_y;
			"length": profile_gets += 1; return sqrt(f_x * f_x + f_y * f_y);
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"x": profile_sets += 1; f_x = As3Rt.num(val); return;
			"y": profile_sets += 1; f_y = As3Rt.num(val); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"clone": profile_calls += 1; return m_clone();
			"offset": profile_calls += 1; m_offset(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"add": profile_calls += 1; return m_add(args[0]);
			"subtract": profile_calls += 1; return m_subtract(args[0]);
			"equals": profile_calls += 1; return m_equals(args[0]);
			"normalize": profile_calls += 1; m_normalize(As3Rt.num(args[0])); return null;
			"setTo": profile_calls += 1; m_setTo(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"copyFrom": profile_calls += 1; m_copyFrom(args[0]); return null;
			"toString": profile_calls += 1; return _as3_to_string();
		return super._as3_call(method_name, args);


class As3Rectangle extends As3Object:
	var f_x : float = 0.0;
	var f_y : float = 0.0;
	var f_width : float = 0.0;
	var f_height : float = 0.0;

	func _init(x : float = 0.0, y : float = 0.0, width : float = 0.0, height : float = 0.0) -> void :
		f_x = x;
		f_y = y;
		f_width = width;
		f_height = height;

	func _as3_class_name() -> String :
		return "flash.geom.Rectangle";

	func _gc_can_cycle() -> bool :
		return false;

	func to_rect2() -> Rect2 :
		return Rect2(f_x, f_y, f_width, f_height);

	func to_rect2i() -> Rect2i :
		return Rect2i(int(f_x), int(f_y), int(f_width), int(f_height));

	func _g_left() -> float : return f_x;
	func _s_left(v : float) -> void : f_width += f_x - v; f_x = v;
	func _g_top() -> float : return f_y;
	func _s_top(v : float) -> void : f_height += f_y - v; f_y = v;
	func _g_right() -> float : return f_x + f_width;
	func _s_right(v : float) -> void : f_width = v - f_x;
	func _g_bottom() -> float : return f_y + f_height;
	func _s_bottom(v : float) -> void : f_height = v - f_y;
	func _g_topLeft() -> As3Point : return As3Point.new(f_x, f_y);
	func _g_bottomRight() -> As3Point : return As3Point.new(f_x + f_width, f_y + f_height);
	func _g_size() -> As3Point : return As3Point.new(f_width, f_height);

	func m_clone() -> As3Rectangle :
		return As3Rectangle.new(f_x, f_y, f_width, f_height);

	func m_isEmpty() -> bool :
		return f_width <= 0.0 || f_height <= 0.0;

	func m_setEmpty() -> void :
		f_x = 0.0; f_y = 0.0; f_width = 0.0; f_height = 0.0;

	func m_offset(dx : float, dy : float) -> void :
		f_x += dx; f_y += dy;

	func m_offsetPoint(pt : As3Point) -> void :
		if (pt != null) : f_x += pt.f_x; f_y += pt.f_y;

	func m_inflate(dx : float, dy : float) -> void :
		f_x -= dx; f_width += dx * 2.0; f_y -= dy; f_height += dy * 2.0;

	func m_contains(px : float, py : float) -> bool :
		return px >= f_x && px < f_x + f_width && py >= f_y && py < f_y + f_height;

	func m_containsPoint(pt : As3Point) -> bool :
		return pt != null && m_contains(pt.f_x, pt.f_y);

	func m_intersects(other : As3Rectangle) -> bool :
		if (other == null || m_isEmpty() || other.m_isEmpty()) :
			return false;
		return !(f_x + f_width <= other.f_x || other.f_x + other.f_width <= f_x
			|| f_y + f_height <= other.f_y || other.f_y + other.f_height <= f_y);

	func m_intersection(other : As3Rectangle) -> As3Rectangle :
		if (!m_intersects(other)) :
			return As3Rectangle.new();
		var x0 : float = maxf(f_x, other.f_x);
		var y0 : float = maxf(f_y, other.f_y);
		var x1 : float = minf(f_x + f_width, other.f_x + other.f_width);
		var y1 : float = minf(f_y + f_height, other.f_y + other.f_height);
		return As3Rectangle.new(x0, y0, maxf(0.0, x1 - x0), maxf(0.0, y1 - y0));

	func m_union(other : As3Rectangle) -> As3Rectangle :
		if (other == null || other.m_isEmpty()) :
			return m_clone();
		if (m_isEmpty()) :
			return other.m_clone();
		var x0 : float = minf(f_x, other.f_x);
		var y0 : float = minf(f_y, other.f_y);
		var x1 : float = maxf(f_x + f_width, other.f_x + other.f_width);
		var y1 : float = maxf(f_y + f_height, other.f_y + other.f_height);
		return As3Rectangle.new(x0, y0, x1 - x0, y1 - y0);

	func m_equals(other : As3Rectangle) -> bool :
		return other != null && f_x == other.f_x && f_y == other.f_y && f_width == other.f_width && f_height == other.f_height;

	func _as3_get(key : Variant) -> Variant :
		match key :
			"x": profile_gets += 1; return f_x;
			"y": profile_gets += 1; return f_y;
			"width": profile_gets += 1; return f_width;
			"height": profile_gets += 1; return f_height;
			"left": profile_gets += 1; return f_x;
			"top": profile_gets += 1; return f_y;
			"right": profile_gets += 1; return f_x + f_width;
			"bottom": profile_gets += 1; return f_y + f_height;
			"topLeft": profile_gets += 1; return _g_topLeft();
			"bottomRight": profile_gets += 1; return _g_bottomRight();
			"size": profile_gets += 1; return _g_size();
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"x": profile_sets += 1; f_x = As3Rt.num(val); return;
			"y": profile_sets += 1; f_y = As3Rt.num(val); return;
			"width": profile_sets += 1; f_width = As3Rt.num(val); return;
			"height": profile_sets += 1; f_height = As3Rt.num(val); return;
			"left": profile_sets += 1; _s_left(As3Rt.num(val)); return;
			"top": profile_sets += 1; _s_top(As3Rt.num(val)); return;
			"right": profile_sets += 1; _s_right(As3Rt.num(val)); return;
			"bottom": profile_sets += 1; _s_bottom(As3Rt.num(val)); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"clone": profile_calls += 1; return m_clone();
			"isEmpty": profile_calls += 1; return m_isEmpty();
			"setEmpty": profile_calls += 1; m_setEmpty(); return null;
			"offset": profile_calls += 1; m_offset(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"offsetPoint": profile_calls += 1; m_offsetPoint(args[0]); return null;
			"inflate": profile_calls += 1; m_inflate(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"contains": profile_calls += 1; return m_contains(As3Rt.num(args[0]), As3Rt.num(args[1]));
			"containsPoint": profile_calls += 1; return m_containsPoint(args[0]);
			"intersects": profile_calls += 1; return m_intersects(args[0]);
			"intersection": profile_calls += 1; return m_intersection(args[0]);
			"union": profile_calls += 1; return m_union(args[0]);
			"equals": profile_calls += 1; return m_equals(args[0]);
		return super._as3_call(method_name, args);


class As3Matrix extends As3Object:
	var f_a : float = 1.0;
	var f_b : float = 0.0;
	var f_c : float = 0.0;
	var f_d : float = 1.0;
	var f_tx : float = 0.0;
	var f_ty : float = 0.0;

	func _init(a : float = 1.0, b : float = 0.0, c : float = 0.0, d : float = 1.0, tx : float = 0.0, ty : float = 0.0) -> void :
		f_a = a; f_b = b; f_c = c; f_d = d; f_tx = tx; f_ty = ty;

	func _as3_class_name() -> String :
		return "flash.geom.Matrix";

	func _gc_can_cycle() -> bool :
		return false;

	func to_transform2d() -> Transform2D :
		return Transform2D(Vector2(f_a, f_b), Vector2(f_c, f_d), Vector2(f_tx, f_ty));

	static func from_transform2d(t : Transform2D) -> As3Matrix :
		return As3Matrix.new(t.x.x, t.x.y, t.y.x, t.y.y, t.origin.x, t.origin.y);

	func m_identity() -> void :
		f_a = 1.0; f_b = 0.0; f_c = 0.0; f_d = 1.0; f_tx = 0.0; f_ty = 0.0;

	func m_clone() -> As3Matrix :
		return As3Matrix.new(f_a, f_b, f_c, f_d, f_tx, f_ty);

	func m_translate(dx : float, dy : float) -> void :
		f_tx += dx;
		f_ty += dy;

	func m_scale(sx : float, sy : float) -> void :
		f_a *= sx; f_b *= sy; f_c *= sx; f_d *= sy; f_tx *= sx; f_ty *= sy;

	func m_rotate(angle : float) -> void :
		var cs : float = cos(angle);
		var sn : float = sin(angle);
		var na : float = f_a * cs - f_b * sn;
		var nb : float = f_a * sn + f_b * cs;
		var nc : float = f_c * cs - f_d * sn;
		var nd : float = f_c * sn + f_d * cs;
		var ntx : float = f_tx * cs - f_ty * sn;
		var nty : float = f_tx * sn + f_ty * cs;
		f_a = na; f_b = nb; f_c = nc; f_d = nd; f_tx = ntx; f_ty = nty;

	func m_concat(m : As3Matrix) -> void :
		if (m == null) :
			return;
		var na : float = f_a * m.f_a + f_b * m.f_c;
		var nb : float = f_a * m.f_b + f_b * m.f_d;
		var nc : float = f_c * m.f_a + f_d * m.f_c;
		var nd : float = f_c * m.f_b + f_d * m.f_d;
		var ntx : float = f_tx * m.f_a + f_ty * m.f_c + m.f_tx;
		var nty : float = f_tx * m.f_b + f_ty * m.f_d + m.f_ty;
		f_a = na; f_b = nb; f_c = nc; f_d = nd; f_tx = ntx; f_ty = nty;

	func m_invert() -> void :
		var det : float = f_a * f_d - f_b * f_c;
		if (is_zero_approx(det)) :
			m_identity();
			return;
		var inv : float = 1.0 / det;
		var na : float = f_d * inv;
		var nb : float = -f_b * inv;
		var nc : float = -f_c * inv;
		var nd : float = f_a * inv;
		var ntx : float = -(f_tx * na + f_ty * nc);
		var nty : float = -(f_tx * nb + f_ty * nd);
		f_a = na; f_b = nb; f_c = nc; f_d = nd; f_tx = ntx; f_ty = nty;

	func m_transformPoint(pt : As3Point) -> As3Point :
		return As3Point.new(f_a * pt.f_x + f_c * pt.f_y + f_tx, f_b * pt.f_x + f_d * pt.f_y + f_ty);

	func m_deltaTransformPoint(pt : As3Point) -> As3Point :
		return As3Point.new(f_a * pt.f_x + f_c * pt.f_y, f_b * pt.f_x + f_d * pt.f_y);

	func m_createBox(sx : float, sy : float, rot : float = 0.0, tx : float = 0.0, ty : float = 0.0) -> void :
		m_identity();
		m_rotate(rot);
		m_scale(sx, sy);
		m_translate(tx, ty);

	func m_createGradientBox(width : float, height : float, rot : float = 0.0, tx : float = 0.0, ty : float = 0.0) -> void :
		m_createBox(width / 1638.4, height / 1638.4, rot, tx + width * 0.5, ty + height * 0.5);

	func m_setTo(a : float, b : float, c : float, d : float, tx : float, ty : float) -> void :
		f_a = a; f_b = b; f_c = c; f_d = d; f_tx = tx; f_ty = ty;

	func m_copyFrom(source : As3Matrix) -> void :
		if (source != null) :
			f_a = source.f_a; f_b = source.f_b; f_c = source.f_c;
			f_d = source.f_d; f_tx = source.f_tx; f_ty = source.f_ty;

	func _as3_to_string() -> String :
		return "(a=%s, b=%s, c=%s, d=%s, tx=%s, ty=%s)" % [
			As3Rt.to_str(f_a), As3Rt.to_str(f_b), As3Rt.to_str(f_c),
			As3Rt.to_str(f_d), As3Rt.to_str(f_tx), As3Rt.to_str(f_ty)];

	func _as3_get(key : Variant) -> Variant :
		match key :
			"a": profile_gets += 1; return f_a;
			"b": profile_gets += 1; return f_b;
			"c": profile_gets += 1; return f_c;
			"d": profile_gets += 1; return f_d;
			"tx": profile_gets += 1; return f_tx;
			"ty": profile_gets += 1; return f_ty;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"a": profile_sets += 1; f_a = As3Rt.num(val); return;
			"b": profile_sets += 1; f_b = As3Rt.num(val); return;
			"c": profile_sets += 1; f_c = As3Rt.num(val); return;
			"d": profile_sets += 1; f_d = As3Rt.num(val); return;
			"tx": profile_sets += 1; f_tx = As3Rt.num(val); return;
			"ty": profile_sets += 1; f_ty = As3Rt.num(val); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"identity": profile_calls += 1; m_identity(); return null;
			"clone": profile_calls += 1; return m_clone();
			"translate": profile_calls += 1; m_translate(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"scale": profile_calls += 1; m_scale(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"rotate": profile_calls += 1; m_rotate(As3Rt.num(args[0])); return null;
			"concat": profile_calls += 1; m_concat(args[0]); return null;
			"invert": profile_calls += 1; m_invert(); return null;
			"transformPoint": profile_calls += 1; return m_transformPoint(args[0]);
			"deltaTransformPoint": profile_calls += 1; return m_deltaTransformPoint(args[0]);
			"createBox":
				profile_calls += 1;
				m_createBox(
					As3Rt.num(args[0]),
					As3Rt.num(args[1]),
					As3Rt.num(args[2]) if args.size() > 2 else 0.0,
					As3Rt.num(args[3]) if args.size() > 3 else 0.0,
					As3Rt.num(args[4]) if args.size() > 4 else 0.0);
				return null;
			"createGradientBox":
				profile_calls += 1;
				m_createGradientBox(
					As3Rt.num(args[0]),
					As3Rt.num(args[1]),
					As3Rt.num(args[2]) if args.size() > 2 else 0.0,
					As3Rt.num(args[3]) if args.size() > 3 else 0.0,
					As3Rt.num(args[4]) if args.size() > 4 else 0.0);
				return null;
			"setTo":
				profile_calls += 1;
				m_setTo(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]),
					As3Rt.num(args[3]), As3Rt.num(args[4]), As3Rt.num(args[5]));
				return null;
			"copyFrom":
				profile_calls += 1;
				m_copyFrom(args[0]);
				return null;
			"toString":
				profile_calls += 1;
				return _as3_to_string();
		return super._as3_call(method_name, args);


class As3ColorTransform extends As3Object:
	var f_redMultiplier : float = 1.0;
	var f_greenMultiplier : float = 1.0;
	var f_blueMultiplier : float = 1.0;
	var f_alphaMultiplier : float = 1.0;
	var f_redOffset : float = 0.0;
	var f_greenOffset : float = 0.0;
	var f_blueOffset : float = 0.0;
	var f_alphaOffset : float = 0.0;

	func _init(rm : float = 1.0, gm : float = 1.0, bm : float = 1.0, am : float = 1.0,
			ro : float = 0.0, go : float = 0.0, bo : float = 0.0, ao : float = 0.0) -> void :
		f_redMultiplier = rm; f_greenMultiplier = gm; f_blueMultiplier = bm; f_alphaMultiplier = am;
		f_redOffset = ro; f_greenOffset = go; f_blueOffset = bo; f_alphaOffset = ao;

	func _as3_class_name() -> String :
		return "flash.geom.ColorTransform";

	func _gc_can_cycle() -> bool :
		return false;

	func mult_color() -> Color :
		return Color(f_redMultiplier, f_greenMultiplier, f_blueMultiplier, f_alphaMultiplier);

	func offset_color_norm() -> Color :
		return Color(f_redOffset / 255.0, f_greenOffset / 255.0, f_blueOffset / 255.0, f_alphaOffset / 255.0);

	func offset_color_raw() -> Color :
		return Color(f_redOffset, f_greenOffset, f_blueOffset, f_alphaOffset);

	func m_concat(second : As3ColorTransform) -> void :
		if (second == null) :
			return;
		f_redOffset += f_redMultiplier * second.f_redOffset;
		f_greenOffset += f_greenMultiplier * second.f_greenOffset;
		f_blueOffset += f_blueMultiplier * second.f_blueOffset;
		f_alphaOffset += f_alphaMultiplier * second.f_alphaOffset;
		f_redMultiplier *= second.f_redMultiplier;
		f_greenMultiplier *= second.f_greenMultiplier;
		f_blueMultiplier *= second.f_blueMultiplier;
		f_alphaMultiplier *= second.f_alphaMultiplier;

	func _g_color() -> int :
		return ((int(f_redOffset) & 0xff) << 16) | ((int(f_greenOffset) & 0xff) << 8) | (int(f_blueOffset) & 0xff);

	func _s_color(v : int) -> void :
		f_redMultiplier = 0.0;
		f_greenMultiplier = 0.0;
		f_blueMultiplier = 0.0;
		f_redOffset = float((v >> 16) & 0xff);
		f_greenOffset = float((v >> 8) & 0xff);
		f_blueOffset = float(v & 0xff);

	func m_clone() -> As3ColorTransform :
		return As3ColorTransform.new(f_redMultiplier, f_greenMultiplier, f_blueMultiplier, f_alphaMultiplier,
			f_redOffset, f_greenOffset, f_blueOffset, f_alphaOffset);

	func _as3_to_string() -> String :
		return "(redMultiplier=%s, greenMultiplier=%s, blueMultiplier=%s, alphaMultiplier=%s, redOffset=%s, greenOffset=%s, blueOffset=%s, alphaOffset=%s)" % [
			As3Rt.to_str(f_redMultiplier), As3Rt.to_str(f_greenMultiplier), As3Rt.to_str(f_blueMultiplier), As3Rt.to_str(f_alphaMultiplier),
			As3Rt.to_str(f_redOffset), As3Rt.to_str(f_greenOffset), As3Rt.to_str(f_blueOffset), As3Rt.to_str(f_alphaOffset)];

	func _as3_get(key : Variant) -> Variant :
		match key :
			"redMultiplier": profile_gets += 1; return f_redMultiplier;
			"greenMultiplier": profile_gets += 1; return f_greenMultiplier;
			"blueMultiplier": profile_gets += 1; return f_blueMultiplier;
			"alphaMultiplier": profile_gets += 1; return f_alphaMultiplier;
			"redOffset": profile_gets += 1; return f_redOffset;
			"greenOffset": profile_gets += 1; return f_greenOffset;
			"blueOffset": profile_gets += 1; return f_blueOffset;
			"alphaOffset": profile_gets += 1; return f_alphaOffset;
			"color": profile_gets += 1; return _g_color();
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"redMultiplier": profile_sets += 1; f_redMultiplier = As3Rt.num(val); return;
			"greenMultiplier": profile_sets += 1; f_greenMultiplier = As3Rt.num(val); return;
			"blueMultiplier": profile_sets += 1; f_blueMultiplier = As3Rt.num(val); return;
			"alphaMultiplier": profile_sets += 1; f_alphaMultiplier = As3Rt.num(val); return;
			"redOffset": profile_sets += 1; f_redOffset = As3Rt.num(val); return;
			"greenOffset": profile_sets += 1; f_greenOffset = As3Rt.num(val); return;
			"blueOffset": profile_sets += 1; f_blueOffset = As3Rt.num(val); return;
			"alphaOffset": profile_sets += 1; f_alphaOffset = As3Rt.num(val); return;
			"color": profile_sets += 1; _s_color(As3Rt.u32(val)); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"concat":
				profile_calls += 1;
				m_concat(args[0]);
				return null;
			"toString":
				profile_calls += 1;
				return _as3_to_string();
		return super._as3_call(method_name, args);


## flash.geom.Transform — mirrors Ruffle's flash/geom/transform.rs.
class As3Transform extends As3Object:
	var _owner_ref : WeakRef;

	func _init(owner : As3Object = null) -> void :
		if (owner != null) :
			_owner_ref = weakref(owner);

	func _as3_class_name() -> String :
		return "flash.geom.Transform";

	func _owner() -> Variant :
		return _owner_ref.get_ref() if _owner_ref != null else null;

	func _g_matrix() -> As3Matrix :
		var o : Variant = _owner();
		if (o != null && o.has_method("get_local_matrix")) :
			return As3Matrix.from_transform2d(o.get_local_matrix());
		return As3Matrix.new();

	func _s_matrix(val : Variant) -> void :
		var o : Variant = _owner();
		if (o != null && val is As3Matrix && o.has_method("set_local_matrix")) :
			o.set_local_matrix((val as As3Matrix).to_transform2d());

	func _g_colorTransform() -> As3ColorTransform :
		var o : Variant = _owner();
		if (o != null && o.has_method("get_color_transform")) :
			return (o.get_color_transform() as As3ColorTransform).m_clone();
		return As3ColorTransform.new();

	func _s_colorTransform(val : Variant) -> void :
		var o : Variant = _owner();
		if (o != null && val is As3ColorTransform && o.has_method("set_color_transform")) :
			o.set_color_transform((val as As3ColorTransform).m_clone());

	func _g_concatenatedMatrix() -> As3Matrix :
		var o : Variant = _owner();
		if (o != null && o.has_method("local_to_global_matrix")) :
			return As3Matrix.from_transform2d(o.local_to_global_matrix());
		return As3Matrix.new();

	func _g_concatenatedColorTransform() -> As3ColorTransform :
		var o : Variant = _owner();
		if (o != null && o.has_method("concatenated_color_transform")) :
			return o.concatenated_color_transform();
		return As3ColorTransform.new();

	func _g_pixelBounds() -> As3Rectangle :
		var o : Variant = _owner();
		if (o != null && o.has_method("get_pixel_bounds")) :
			return o.get_pixel_bounds();
		return As3Rectangle.new();

	func _as3_get(key : Variant) -> Variant :
		match key :
			"matrix": profile_gets += 1; return _g_matrix();
			"colorTransform": profile_gets += 1; return _g_colorTransform();
			"concatenatedMatrix": profile_gets += 1; return _g_concatenatedMatrix();
			"concatenatedColorTransform": profile_gets += 1; return _g_concatenatedColorTransform();
			"pixelBounds": profile_gets += 1; return _g_pixelBounds();
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"matrix": profile_sets += 1; _s_matrix(val); return;
			"colorTransform": profile_sets += 1; _s_colorTransform(val); return;
		super._as3_set(key, val);


## flash.filters.BitmapFilter base class and all 8 SWF filters + DisplacementMapFilter.
class As3BitmapFilter extends As3Object:
	func _as3_class_name() -> String :
		return "flash.filters.BitmapFilter";

	func _as3_is_type(type_name : String) -> bool :
		return type_name == "flash.filters.BitmapFilter" || super._as3_is_type(type_name);

	func m_clone() -> As3BitmapFilter :
		return As3BitmapFilter.new();

	func to_render_filter() -> Dictionary :
		return {};

	func _as3_call(method_name : String, args : Array) -> Variant :
		if (method_name == "clone") :
			profile_calls += 1;
			return m_clone();
		return super._as3_call(method_name, args);


static func _filter_color(rgb : int, alpha : float) -> Color :
	var c : Color = Color.hex(((rgb & 0xffffff) << 8) | 255);
	c.a = clampf(alpha, 0.0, 1.0);
	return c;


static func _array_to_floats(arr : Variant, fallback : PackedFloat32Array = PackedFloat32Array()) -> PackedFloat32Array :
	var out := PackedFloat32Array();
	if (arr is As3Object && arr.get("elements") is Array) :
		for v : Variant in arr.elements :
			out.append(As3Rt.num(v));
		return out;
	if (arr is Array) :
		for v : Variant in arr :
			out.append(As3Rt.num(v));
		return out;
	return fallback;


class As3BlurFilter extends As3BitmapFilter:
	var f_blurX : float = 4.0;
	var f_blurY : float = 4.0;
	var f_quality : int = 1;

	func _init(bx : float = 4.0, by : float = 4.0, q : int = 1) -> void :
		f_blurX = bx; f_blurY = by; f_quality = q;

	func _as3_class_name() -> String :
		return "flash.filters.BlurFilter";

	func m_clone() -> As3BitmapFilter :
		return As3BlurFilter.new(f_blurX, f_blurY, f_quality);

	func to_render_filter() -> Dictionary :
		return {"type": 1, "blur": Vector2(clampf(f_blurX, 0.0, 255.0), clampf(f_blurY, 0.0, 255.0)),
			"passes": clampi(f_quality, 0, 15), "composite": true, "on_top": false, "inner": false, "knockout": false};

	func _as3_get(key : Variant) -> Variant :
		match key :
			"blurX": return f_blurX;
			"blurY": return f_blurY;
			"quality": return f_quality;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"blurX": f_blurX = As3Rt.num(val); return;
			"blurY": f_blurY = As3Rt.num(val); return;
			"quality": f_quality = As3Rt.i32(val); return;
		super._as3_set(key, val);


class As3GlowFilter extends As3BitmapFilter:
	var f_color : int = 0xff0000;
	var f_alpha : float = 1.0;
	var f_blurX : float = 6.0;
	var f_blurY : float = 6.0;
	var f_strength : float = 2.0;
	var f_quality : int = 1;
	var f_inner : bool = false;
	var f_knockout : bool = false;

	func _init(col : int = 0xff0000, a : float = 1.0, bx : float = 6.0, by : float = 6.0,
			st : float = 2.0, q : int = 1, inn : bool = false, ko : bool = false) -> void :
		f_color = col; f_alpha = a; f_blurX = bx; f_blurY = by;
		f_strength = st; f_quality = q; f_inner = inn; f_knockout = ko;

	func _as3_class_name() -> String :
		return "flash.filters.GlowFilter";

	func m_clone() -> As3BitmapFilter :
		return As3GlowFilter.new(f_color, f_alpha, f_blurX, f_blurY, f_strength, f_quality, f_inner, f_knockout);

	func to_render_filter() -> Dictionary :
		return {"type": 2, "blur": Vector2(clampf(f_blurX, 0.0, 255.0), clampf(f_blurY, 0.0, 255.0)),
			"passes": clampi(f_quality, 0, 15), "composite": true, "on_top": false,
			"color": As3Geom._filter_color(f_color, f_alpha), "strength": clampf(f_strength, 0.0, 255.0),
			"inner": f_inner, "knockout": f_knockout};

	func _as3_get(key : Variant) -> Variant :
		match key :
			"color": return f_color;
			"alpha": return f_alpha;
			"blurX": return f_blurX;
			"blurY": return f_blurY;
			"strength": return f_strength;
			"quality": return f_quality;
			"inner": return f_inner;
			"knockout": return f_knockout;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"color": f_color = As3Rt.u32(val); return;
			"alpha": f_alpha = As3Rt.num(val); return;
			"blurX": f_blurX = As3Rt.num(val); return;
			"blurY": f_blurY = As3Rt.num(val); return;
			"strength": f_strength = As3Rt.num(val); return;
			"quality": f_quality = As3Rt.i32(val); return;
			"inner": f_inner = As3Rt.truthy(val); return;
			"knockout": f_knockout = As3Rt.truthy(val); return;
		super._as3_set(key, val);


class As3DropShadowFilter extends As3BitmapFilter:
	var f_distance : float = 4.0;
	var f_angle : float = 45.0;
	var f_color : int = 0x000000;
	var f_alpha : float = 1.0;
	var f_blurX : float = 4.0;
	var f_blurY : float = 4.0;
	var f_strength : float = 1.0;
	var f_quality : int = 1;
	var f_inner : bool = false;
	var f_knockout : bool = false;
	var f_hideObject : bool = false;

	func _init(dist : float = 4.0, ang : float = 45.0, col : int = 0x000000, a : float = 1.0,
			bx : float = 4.0, by : float = 4.0, st : float = 1.0, q : int = 1,
			inn : bool = false, ko : bool = false, hide : bool = false) -> void :
		f_distance = dist; f_angle = ang; f_color = col; f_alpha = a;
		f_blurX = bx; f_blurY = by; f_strength = st; f_quality = q;
		f_inner = inn; f_knockout = ko; f_hideObject = hide;

	func _as3_class_name() -> String :
		return "flash.filters.DropShadowFilter";

	func m_clone() -> As3BitmapFilter :
		return As3DropShadowFilter.new(f_distance, f_angle, f_color, f_alpha,
			f_blurX, f_blurY, f_strength, f_quality, f_inner, f_knockout, f_hideObject);

	func to_render_filter() -> Dictionary :
		var rad : float = deg_to_rad(f_angle);
		return {"type": 0, "blur": Vector2(clampf(f_blurX, 0.0, 255.0), clampf(f_blurY, 0.0, 255.0)),
			"offset": Vector2.from_angle(rad) * f_distance,
			"passes": clampi(f_quality, 0, 15), "composite": !f_hideObject, "on_top": false,
			"color": As3Geom._filter_color(f_color, f_alpha), "strength": clampf(f_strength, 0.0, 255.0),
			"inner": f_inner, "knockout": f_knockout};

	func _as3_get(key : Variant) -> Variant :
		match key :
			"distance": return f_distance;
			"angle": return f_angle;
			"color": return f_color;
			"alpha": return f_alpha;
			"blurX": return f_blurX;
			"blurY": return f_blurY;
			"strength": return f_strength;
			"quality": return f_quality;
			"inner": return f_inner;
			"knockout": return f_knockout;
			"hideObject": return f_hideObject;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"distance": f_distance = As3Rt.num(val); return;
			"angle": f_angle = As3Rt.num(val); return;
			"color": f_color = As3Rt.u32(val); return;
			"alpha": f_alpha = As3Rt.num(val); return;
			"blurX": f_blurX = As3Rt.num(val); return;
			"blurY": f_blurY = As3Rt.num(val); return;
			"strength": f_strength = As3Rt.num(val); return;
			"quality": f_quality = As3Rt.i32(val); return;
			"inner": f_inner = As3Rt.truthy(val); return;
			"knockout": f_knockout = As3Rt.truthy(val); return;
			"hideObject": f_hideObject = As3Rt.truthy(val); return;
		super._as3_set(key, val);


class As3BevelFilter extends As3BitmapFilter:
	var f_distance : float = 4.0;
	var f_angle : float = 45.0;
	var f_highlightColor : int = 0xffffff;
	var f_highlightAlpha : float = 1.0;
	var f_shadowColor : int = 0x000000;
	var f_shadowAlpha : float = 1.0;
	var f_blurX : float = 4.0;
	var f_blurY : float = 4.0;
	var f_strength : float = 1.0;
	var f_quality : int = 1;
	var f_type : String = "inner";
	var f_knockout : bool = false;

	func _init(dist : float = 4.0, ang : float = 45.0, hcol : int = 0xffffff, ha : float = 1.0,
			scol : int = 0x000000, sa : float = 1.0, bx : float = 4.0, by : float = 4.0,
			st : float = 1.0, q : int = 1, tp : String = "inner", ko : bool = false) -> void :
		f_distance = dist; f_angle = ang; f_highlightColor = hcol; f_highlightAlpha = ha;
		f_shadowColor = scol; f_shadowAlpha = sa; f_blurX = bx; f_blurY = by;
		f_strength = st; f_quality = q; f_type = tp; f_knockout = ko;

	func _as3_class_name() -> String :
		return "flash.filters.BevelFilter";

	func m_clone() -> As3BitmapFilter :
		return As3BevelFilter.new(f_distance, f_angle, f_highlightColor, f_highlightAlpha,
			f_shadowColor, f_shadowAlpha, f_blurX, f_blurY, f_strength, f_quality, f_type, f_knockout);

	func to_render_filter() -> Dictionary :
		var rad : float = deg_to_rad(f_angle);
		return {"type": 3, "blur": Vector2(clampf(f_blurX, 0.0, 255.0), clampf(f_blurY, 0.0, 255.0)),
			"offset": Vector2.from_angle(rad) * f_distance,
			"passes": clampi(f_quality, 0, 15), "composite": true,
			"on_top": f_type == "full", "inner": f_type == "inner", "knockout": f_knockout,
			"color": As3Geom._filter_color(f_shadowColor, f_shadowAlpha),
			"highlight": As3Geom._filter_color(f_highlightColor, f_highlightAlpha),
			"strength": clampf(f_strength, 0.0, 255.0)};

	func _as3_get(key : Variant) -> Variant :
		match key :
			"distance": return f_distance;
			"angle": return f_angle;
			"highlightColor": return f_highlightColor;
			"highlightAlpha": return f_highlightAlpha;
			"shadowColor": return f_shadowColor;
			"shadowAlpha": return f_shadowAlpha;
			"blurX": return f_blurX;
			"blurY": return f_blurY;
			"strength": return f_strength;
			"quality": return f_quality;
			"type": return f_type;
			"knockout": return f_knockout;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"distance": f_distance = As3Rt.num(val); return;
			"angle": f_angle = As3Rt.num(val); return;
			"highlightColor": f_highlightColor = As3Rt.u32(val); return;
			"highlightAlpha": f_highlightAlpha = As3Rt.num(val); return;
			"shadowColor": f_shadowColor = As3Rt.u32(val); return;
			"shadowAlpha": f_shadowAlpha = As3Rt.num(val); return;
			"blurX": f_blurX = As3Rt.num(val); return;
			"blurY": f_blurY = As3Rt.num(val); return;
			"strength": f_strength = As3Rt.num(val); return;
			"quality": f_quality = As3Rt.i32(val); return;
			"type": f_type = As3Rt.to_str(val); return;
			"knockout": f_knockout = As3Rt.truthy(val); return;
		super._as3_set(key, val);


class As3ColorMatrixFilter extends As3BitmapFilter:
	const IDENTITY : Array = [
		1.0, 0.0, 0.0, 0.0, 0.0,
		0.0, 1.0, 0.0, 0.0, 0.0,
		0.0, 0.0, 1.0, 0.0, 0.0,
		0.0, 0.0, 0.0, 1.0, 0.0,
	];
	var _matrix : PackedFloat32Array = PackedFloat32Array(IDENTITY);

	func _init(mat : Variant = null) -> void :
		if (mat != null) :
			_set_matrix(mat);

	func _as3_class_name() -> String :
		return "flash.filters.ColorMatrixFilter";

	func _set_matrix(val : Variant) -> void :
		var parsed : PackedFloat32Array = As3Geom._array_to_floats(val, PackedFloat32Array(IDENTITY));
		if (parsed.size() < 20) :
			var padded := PackedFloat32Array();
			padded.resize(20);
			for i in range(parsed.size()) :
				padded[i] = parsed[i];
			parsed = padded;
		elif (parsed.size() > 20) :
			parsed = parsed.slice(0, 20);
		_matrix = parsed;

	func _get_matrix_as3() -> Variant :
		var arr : Array = [];
		for v : float in _matrix :
			arr.append(v);
		return As3Data.As3Array.new(arr, false, true);

	func m_clone() -> As3BitmapFilter :
		var copy := As3ColorMatrixFilter.new();
		copy._matrix = _matrix.duplicate();
		return copy;

	func to_render_filter() -> Dictionary :
		return {"type": 6, "matrix": _matrix.duplicate()};

	func _as3_get(key : Variant) -> Variant :
		if (key == "matrix") :
			return _get_matrix_as3();
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		if (key == "matrix") :
			_set_matrix(val);
			return;
		super._as3_set(key, val);


class As3ConvolutionFilter extends As3BitmapFilter:
	var f_matrixX : int = 0;
	var f_matrixY : int = 0;
	var _matrix : PackedFloat32Array = PackedFloat32Array();
	var f_divisor : float = 1.0;
	var f_bias : float = 0.0;
	var f_preserveAlpha : bool = true;
	var f_clamp : bool = true;
	var f_color : int = 0x000000;
	var f_alpha : float = 0.0;

	func _init(mx : int = 0, my : int = 0, mat : Variant = null, div : float = 1.0,
			bias : float = 0.0, preserve : bool = true, cl : bool = true,
			col : int = 0x000000, a : float = 0.0) -> void :
		f_matrixX = mx; f_matrixY = my;
		if (mat != null) :
			_matrix = As3Geom._array_to_floats(mat);
		f_divisor = div; f_bias = bias; f_preserveAlpha = preserve;
		f_clamp = cl; f_color = col; f_alpha = a;

	func _as3_class_name() -> String :
		return "flash.filters.ConvolutionFilter";

	func m_clone() -> As3BitmapFilter :
		var copy := As3ConvolutionFilter.new(f_matrixX, f_matrixY, null, f_divisor,
			f_bias, f_preserveAlpha, f_clamp, f_color, f_alpha);
		copy._matrix = _matrix.duplicate();
		return copy;

	func to_render_filter() -> Dictionary :
		var kernel : PackedFloat32Array = _matrix.duplicate();
		var needed : int = maxi(0, f_matrixX * f_matrixY);
		if (kernel.size() < needed) :
			kernel.resize(needed);
		return {"type": 5, "size": Vector2i(f_matrixX, f_matrixY), "kernel": kernel,
			"divisor": f_divisor, "bias": f_bias, "preserve_alpha": f_preserveAlpha,
			"clamp_edge": f_clamp, "color": As3Geom._filter_color(f_color, f_alpha)};

	func _as3_get(key : Variant) -> Variant :
		match key :
			"matrixX": return f_matrixX;
			"matrixY": return f_matrixY;
			"matrix":
				var arr : Array = [];
				for v : float in _matrix : arr.append(v);
				return As3Data.As3Array.new(arr, false, true);
			"divisor": return f_divisor;
			"bias": return f_bias;
			"preserveAlpha": return f_preserveAlpha;
			"clamp": return f_clamp;
			"color": return f_color;
			"alpha": return f_alpha;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"matrixX": f_matrixX = As3Rt.i32(val); return;
			"matrixY": f_matrixY = As3Rt.i32(val); return;
			"matrix": _matrix = As3Geom._array_to_floats(val); return;
			"divisor": f_divisor = As3Rt.num(val); return;
			"bias": f_bias = As3Rt.num(val); return;
			"preserveAlpha": f_preserveAlpha = As3Rt.truthy(val); return;
			"clamp": f_clamp = As3Rt.truthy(val); return;
			"color": f_color = As3Rt.u32(val); return;
			"alpha": f_alpha = As3Rt.num(val); return;
		super._as3_set(key, val);


class As3GradientFilterBase extends As3BitmapFilter:
	var f_distance : float = 4.0;
	var f_angle : float = 45.0;
	var f_colors : Variant = null;
	var f_alphas : Variant = null;
	var f_ratios : Variant = null;
	var f_blurX : float = 4.0;
	var f_blurY : float = 4.0;
	var f_strength : float = 1.0;
	var f_quality : int = 1;
	var f_type : String = "inner";
	var f_knockout : bool = false;
	var _filter_type : int = 4;

	func _init(dist : float = 4.0, ang : float = 45.0, colors : Variant = null, alphas : Variant = null,
			ratios : Variant = null, bx : float = 4.0, by : float = 4.0, st : float = 1.0,
			q : int = 1, tp : String = "inner", ko : bool = false) -> void :
		f_distance = dist; f_angle = ang; f_colors = colors; f_alphas = alphas; f_ratios = ratios;
		f_blurX = bx; f_blurY = by; f_strength = st; f_quality = q; f_type = tp; f_knockout = ko;

	func to_render_filter() -> Dictionary :
		var cols_f : PackedFloat32Array = As3Geom._array_to_floats(f_colors);
		var alps_f : PackedFloat32Array = As3Geom._array_to_floats(f_alphas);
		var rats_f : PackedFloat32Array = As3Geom._array_to_floats(f_ratios);
		var count : int = mini(cols_f.size(), mini(alps_f.size(), rats_f.size()));
		var p_colors := PackedColorArray();
		var p_ratios := PackedFloat32Array();
		for i in range(count) :
			p_colors.append(As3Geom._filter_color(int(cols_f[i]), alps_f[i]));
			p_ratios.append(clampf(rats_f[i] / 255.0, 0.0, 1.0));
		if (p_colors.is_empty()) :
			p_colors.append(Color(0, 0, 0, 0));
			p_ratios.append(0.0);
		return {"type": _filter_type, "blur": Vector2(clampf(f_blurX, 0.0, 255.0), clampf(f_blurY, 0.0, 255.0)),
			"offset": Vector2.from_angle(deg_to_rad(f_angle)) * f_distance,
			"passes": clampi(f_quality, 0, 15), "composite": true,
			"on_top": f_type == "full", "inner": f_type == "inner", "knockout": f_knockout,
			"colors": p_colors, "ratios": p_ratios, "strength": clampf(f_strength, 0.0, 255.0)};

	func _as3_get(key : Variant) -> Variant :
		match key :
			"distance": return f_distance;
			"angle": return f_angle;
			"colors": return f_colors;
			"alphas": return f_alphas;
			"ratios": return f_ratios;
			"blurX": return f_blurX;
			"blurY": return f_blurY;
			"strength": return f_strength;
			"quality": return f_quality;
			"type": return f_type;
			"knockout": return f_knockout;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"distance": f_distance = As3Rt.num(val); return;
			"angle": f_angle = As3Rt.num(val); return;
			"colors": _gc_write(val); f_colors = val; return;
			"alphas": _gc_write(val); f_alphas = val; return;
			"ratios": _gc_write(val); f_ratios = val; return;
			"blurX": f_blurX = As3Rt.num(val); return;
			"blurY": f_blurY = As3Rt.num(val); return;
			"strength": f_strength = As3Rt.num(val); return;
			"quality": f_quality = As3Rt.i32(val); return;
			"type": f_type = As3Rt.to_str(val); return;
			"knockout": f_knockout = As3Rt.truthy(val); return;
		super._as3_set(key, val);


class As3GradientGlowFilter extends As3GradientFilterBase:
	func _init(dist : float = 4.0, ang : float = 45.0, colors : Variant = null, alphas : Variant = null,
			ratios : Variant = null, bx : float = 4.0, by : float = 4.0, st : float = 1.0,
			q : int = 1, tp : String = "inner", ko : bool = false) -> void :
		super._init(dist, ang, colors, alphas, ratios, bx, by, st, q, tp, ko);
		_filter_type = 4;

	func _as3_class_name() -> String :
		return "flash.filters.GradientGlowFilter";

	func m_clone() -> As3BitmapFilter :
		return As3GradientGlowFilter.new(f_distance, f_angle, f_colors, f_alphas, f_ratios,
			f_blurX, f_blurY, f_strength, f_quality, f_type, f_knockout);


class As3GradientBevelFilter extends As3GradientFilterBase:
	func _init(dist : float = 4.0, ang : float = 45.0, colors : Variant = null, alphas : Variant = null,
			ratios : Variant = null, bx : float = 4.0, by : float = 4.0, st : float = 1.0,
			q : int = 1, tp : String = "inner", ko : bool = false) -> void :
		super._init(dist, ang, colors, alphas, ratios, bx, by, st, q, tp, ko);
		_filter_type = 7;

	func _as3_class_name() -> String :
		return "flash.filters.GradientBevelFilter";

	func m_clone() -> As3BitmapFilter :
		return As3GradientBevelFilter.new(f_distance, f_angle, f_colors, f_alphas, f_ratios,
			f_blurX, f_blurY, f_strength, f_quality, f_type, f_knockout);


class As3DisplacementMapFilter extends As3BitmapFilter:
	var f_mapBitmap : Variant = null;
	var f_mapPoint : As3Point = null;
	var f_componentX : int = 0;
	var f_componentY : int = 0;
	var f_scaleX : float = 0.0;
	var f_scaleY : float = 0.0;
	var f_mode : String = "wrap";
	var f_color : int = 0x000000;
	var f_alpha : float = 0.0;

	func _init(bmp : Variant = null, pt : Variant = null, cx : int = 0, cy : int = 0,
			sx : float = 0.0, sy : float = 0.0, mode : String = "wrap", col : int = 0, a : float = 0.0) -> void :
		f_mapBitmap = bmp; f_mapPoint = pt if pt is As3Point else null;
		f_componentX = cx; f_componentY = cy; f_scaleX = sx; f_scaleY = sy;
		f_mode = mode; f_color = col; f_alpha = a;

	func _as3_class_name() -> String :
		return "flash.filters.DisplacementMapFilter";

	func m_clone() -> As3BitmapFilter :
		return As3DisplacementMapFilter.new(f_mapBitmap, f_mapPoint.m_clone() if f_mapPoint != null else null,
			f_componentX, f_componentY, f_scaleX, f_scaleY, f_mode, f_color, f_alpha);

	func _as3_get(key : Variant) -> Variant :
		match key :
			"mapBitmap": return f_mapBitmap;
			"mapPoint": return f_mapPoint;
			"componentX": return f_componentX;
			"componentY": return f_componentY;
			"scaleX": return f_scaleX;
			"scaleY": return f_scaleY;
			"mode": return f_mode;
			"color": return f_color;
			"alpha": return f_alpha;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"mapBitmap": _gc_write(val); f_mapBitmap = val; return;
			"mapPoint": _gc_write(val); f_mapPoint = val if val is As3Point else null; return;
			"componentX": f_componentX = As3Rt.u32(val); return;
			"componentY": f_componentY = As3Rt.u32(val); return;
			"scaleX": f_scaleX = As3Rt.num(val); return;
			"scaleY": f_scaleY = As3Rt.num(val); return;
			"mode": f_mode = As3Rt.to_str(val); return;
			"color": f_color = As3Rt.u32(val); return;
			"alpha": f_alpha = As3Rt.num(val); return;
		super._as3_set(key, val);
