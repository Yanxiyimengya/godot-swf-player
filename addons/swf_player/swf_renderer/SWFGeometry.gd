@tool
extends RefCounted;

const EPSILON : float = 0.00001;

static func build(shape : Dictionary, ratio : float, metric : Transform2D) -> Array :
	var points : PackedVector2Array = shape.points;
	var end_points : PackedVector2Array = shape.end;
	var attrs : PackedInt32Array = shape.attributes;
	var output : Array = [];
	var edges_by_fill : Dictionary = {};
	var paths_by_line : Dictionary = {};
	var layer : int = 0;
	@warning_ignore("integer_division")
	for i in points.size() / 3 :
		var index : int = i * 4;
		var flags : int = attrs[index + 3];
		if (flags >> 1 != layer) :
			append_layer(output, shape, edges_by_fill, paths_by_line, ratio, metric);
			edges_by_fill.clear();
			paths_by_line.clear();
			layer = flags >> 1;
		var start : Vector2 = points[i * 3];
		var control : Vector2 = points[i * 3 + 1];
		var finish : Vector2 = points[i * 3 + 2];
		if (! end_points.is_empty()) :
			start = start.lerp(end_points[i * 3], ratio);
			control = control.lerp(end_points[i * 3 + 1], ratio);
			finish = finish.lerp(end_points[i * 3 + 2], ratio);
		var path : PackedVector2Array = flatten(start, control, finish);
		var left : int = attrs[index];
		var right : int = attrs[index + 1];
		if (left != right) :
			append_edges(edges_by_fill, left, path, true);
			append_edges(edges_by_fill, right, path, false);
		var stroke : int = attrs[index + 2];
		if (stroke > 0) :
			if (! paths_by_line.has(stroke)) :
				paths_by_line[stroke] = [];
			var paths : Array = paths_by_line[stroke];
			if (paths.is_empty() || (flags & 1) != 0 || paths[-1][-1] != start) :
				paths.append(path);
			else :
				var last : PackedVector2Array = paths[-1];
				last.append_array(path.slice(1));
				paths[-1] = last;
	append_layer(output, shape, edges_by_fill, paths_by_line, ratio, metric);
	return output;

static func flatten(a : Vector2, b : Vector2, c : Vector2) -> PackedVector2Array :
	var curvature : float = (b - a.lerp(c, 0.5)).length();
	var count : int = clampi(ceili(sqrt(curvature / 0.28)), 1, 48);
	var result : PackedVector2Array = PackedVector2Array([a]);
	for i in range(1, count) :
		var t : float = float(i) / count;
		result.append(a.lerp(b, t).lerp(b.lerp(c, t), t));
	result.append(c);
	return result;

static func append_edges(groups : Dictionary, style : int, path : PackedVector2Array, reversed : bool) -> void :
	if (style == 0) :
		return;
	if (! groups.has(style)) :
		groups[style] = [];
	var edges : Array = groups[style];
	for i in range(1, path.size()) :
		if (path[i - 1] != path[i]) :
			edges.append(Vector4(path[i].x, path[i].y, path[i - 1].x, path[i - 1].y) if reversed
				else Vector4(path[i - 1].x, path[i - 1].y, path[i].x, path[i].y));

static func append_layer(out : Array, shape : Dictionary, fills : Dictionary, lines : Dictionary,
		ratio : float, metric : Transform2D) -> void :
	var fill_order : Array = fills.keys();
	fill_order.sort();
	for index : int in fill_order :
		if (index <= shape.fills.size()) :
			var vertices : PackedVector2Array = tessellate(fills[index], shape.winding);
			if (! vertices.is_empty()) :
				out.append({"vertices": vertices, "fill": shape.fills[index - 1]});
	var line_order : Array = lines.keys();
	line_order.sort();
	for index : int in line_order :
		if (index <= shape.lines.size()) :
			var style : Dictionary = shape.lines[index - 1];
			var width : float = lerpf(style.width, style.get("end_width", style.width), ratio);
			var outline_space : Transform2D = stroke_space(metric, width, style);
			var to_local : Transform2D = outline_space.affine_inverse();
			var vertices : PackedVector2Array = PackedVector2Array();
			for path : PackedVector2Array in lines[index] :
				var edge_groups : Dictionary = {};
				if (style.get("pixel_hint", false)) :
					path = snap_stroke(path, metric, outline_space, width);
				var expanded : Array = stroke_outline(outline_space * path, width if width > 0.0 else 1.0, style);
				for outline : PackedVector2Array in expanded :
					append_edges(edge_groups, 1, to_local * outline, false);
				vertices.append_array(tessellate(edge_groups.get(1, []), true));
			if (! vertices.is_empty()) :
				out.append({"vertices": vertices, "fill": style.fill});

static func stroke_space(metric : Transform2D, width : float, style : Dictionary) -> Transform2D :
	var no_h : bool = style.get("no_h_scale", false);
	var no_v : bool = style.get("no_v_scale", false);
	if (width == 0.0 || (no_h && no_v)) :
		return Transform2D(metric.x, metric.y, Vector2.ZERO);
	return Transform2D(Vector2(metric.x.length() if no_h else 1.0, 0.0),
		Vector2(0.0, metric.y.length() if no_v else 1.0), Vector2.ZERO);

static func snap_stroke(path : PackedVector2Array, metric : Transform2D, outline_space : Transform2D,
		width : float) -> PackedVector2Array :
	if (absf(metric.x.y) > EPSILON || absf(metric.y.x) > EPSILON) :
		return path;
	var points : PackedVector2Array = metric * path;
	var original : PackedVector2Array = points.duplicate();
	var pixel_width : Vector2 = (metric * outline_space.affine_inverse()).get_scale().abs() * width;
	for i in range(1, points.size()) :
		for axis in 2 :
			if (is_equal_approx(original[i - 1][axis], original[i][axis])) :
				var thickness : int = maxi(1, roundi(pixel_width[axis]));
				var aligned : float = floorf(original[i][axis]) + 0.5 if thickness & 1 else roundf(original[i][axis]);
				var start : Vector2 = points[i - 1];
				var finish : Vector2 = points[i];
				start[axis] = aligned;
				finish[axis] = aligned;
				points[i - 1] = start;
				points[i] = finish;
	return metric.affine_inverse() * points;

# 按顶点与交点分带，再按环绕规则填充
static func tessellate(raw : Array, nonzero : bool) -> PackedVector2Array :
	var segments : Array[Vector4] = [];
	var events : PackedFloat32Array = PackedFloat32Array();
	for edge : Vector4 in raw :
		if (is_equal_approx(edge.y, edge.w)) :
			continue;
		var direction : float = 1.0 if edge.y < edge.w else -1.0;
		var a : Vector2 = Vector2(edge.x, edge.y) if direction > 0.0 else Vector2(edge.z, edge.w);
		var b : Vector2 = Vector2(edge.z, edge.w) if direction > 0.0 else Vector2(edge.x, edge.y);
		var slope : float = (b.x - a.x) / (b.y - a.y);
		segments.append(Vector4(a.y, b.y, a.x, slope));
		events.append(a.y);
		events.append(b.y);
		# 扫描时单独保存方向
	var ordered : Array[Vector2i] = [];
	var segment_index : int = 0;
	for edge : Vector4 in raw :
		if (! is_equal_approx(edge.y, edge.w)) :
			ordered.append(Vector2i(segment_index, 1 if edge.y < edge.w else -1));
			segment_index += 1;
	ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return segments[a.x].x < segments[b.x].x);
	for i in ordered.size() :
		var a : Vector4 = segments[ordered[i].x];
		for j in range(i + 1, ordered.size()) :
			var b : Vector4 = segments[ordered[j].x];
			if (b.x >= a.y) :
				break;
			var relative : float = a.w - b.w;
			if (absf(relative) <= EPSILON) :
				continue;
			var y : float = b.x + (b.z - at_y(a, b.x)) / relative;
			if (y > b.x + EPSILON && y < minf(a.y, b.y) - EPSILON) :
				events.append(y);
	events.sort();
	var result : PackedVector2Array = PackedVector2Array();
	var active : Array[Vector2i] = [];
	var next : int = 0;
	for i in range(1, events.size()) :
		var top : float = events[i - 1];
		var bottom : float = events[i];
		if (bottom - top < EPSILON) :
			continue;
		var mid : float = (top + bottom) * 0.5;
		while (next < ordered.size() && segments[ordered[next].x].x < mid) :
			active.append(ordered[next]);
			next += 1;
		for j in range(active.size() - 1, -1, -1) :
			if (segments[active[j].x].y <= mid) :
				active.remove_at(j);
		active.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return at_y(segments[a.x], mid) < at_y(segments[b.x], mid));
		var winding : int = 0;
		var left : Vector4 = Vector4.ZERO;
		for entry : Vector2i in active :
			var segment : Vector4 = segments[entry.x];
			var was_inside : bool = winding != 0;
			winding = winding + entry.y if nonzero else 1 - winding;
			if (! was_inside && winding != 0) :
				left = segment;
			elif (was_inside && winding == 0) :
				var a : Vector2 = Vector2(at_y(left, top), top);
				var b : Vector2 = Vector2(at_y(segment, top), top);
				var c : Vector2 = Vector2(at_y(segment, bottom), bottom);
				var d : Vector2 = Vector2(at_y(left, bottom), bottom);
				if (b.x - a.x > EPSILON) :
					result.append_array(PackedVector2Array([a, b, d]));
				if (c.x - d.x > EPSILON) :
					result.append_array(PackedVector2Array([b, c, d]));
	return result;

static func at_y(edge : Vector4, y : float) -> float :
	return edge.z + (y - edge.x) * edge.w;

static func stroke_outline(source : PackedVector2Array, width : float, style : Dictionary) -> Array :
	var points : PackedVector2Array = PackedVector2Array();
	for point : Vector2 in source :
		if (points.is_empty() || ! point.is_equal_approx(points[-1])) :
			points.append(point);
	if (points.size() < 2) :
		return [];
	var closed : bool = points[0].is_equal_approx(points[-1]) && ! style.get("no_close", false);
	if (closed) :
		points.resize(points.size() - 1);
	var half : float = width * 0.5;
	var outline_a : PackedVector2Array = PackedVector2Array();
	var outline_b : PackedVector2Array = PackedVector2Array();
	var last : int = points.size() - 1;
	var first_dir : Vector2 = points[0].direction_to(points[1]);
	var last_dir : Vector2 = points[last - 1].direction_to(points[last]);
	var start_cap : int = style.get("start_cap", 0);
	var end_cap : int = style.get("end_cap", 0);
	for i in points.size() :
		var p : Vector2 = points[i];
		if (! closed && (i == 0 || i == last)) :
			var dir : Vector2 = first_dir if i == 0 else last_dir;
			if (i == 0 && start_cap == 2) :
				p -= dir * half;
			if (i == last && end_cap == 2) :
				p += dir * half;
			outline_a.append(p + normal(dir) * half);
			outline_b.append(p - normal(dir) * half);
			continue;
		var prev : Vector2 = points[posmod(i - 1, points.size())].direction_to(p);
		var next : Vector2 = p.direction_to(points[(i + 1) % points.size()]);
		var turn : float = prev.angle_to(next);
		append_join(outline_a, p, prev, next, turn, half, style);
		append_join(outline_b, p, prev, next, turn, -half, style);
	outline_b.reverse();
	if (closed) :
		outline_a.append(outline_a[0]);
		outline_b.append(outline_b[0]);
		return [outline_a, outline_b];
	if (end_cap == 0) :
		append_arc(outline_a, points[last], normal(last_dir) * half, -PI);
	outline_a.append_array(outline_b);
	if (start_cap == 0) :
		append_arc(outline_a, points[0], -normal(first_dir) * half, -PI);
	outline_a.append(outline_a[0]);
	return [outline_a];

static func normal(dir : Vector2) -> Vector2 :
	return Vector2(-dir.y, dir.x);

static func append_join(path : PackedVector2Array, point : Vector2, prev : Vector2, next : Vector2,
		turn : float, half : float, style : Dictionary) -> void :
	var a : Vector2 = normal(prev) * half;
	var b : Vector2 = normal(next) * half;
	var denominator : float = 1.0 + prev.dot(next);
	var miter : Vector2 = (a + b) / maxf(denominator, EPSILON);
	var join : int = style.get("join", 0);
	var outer : bool = turn * half < 0.0;
	if (denominator > EPSILON && ((! outer && miter.length() < absf(half) * 4.0)
			|| (join == 2 && miter.length() <= absf(half) * float(style.get("miter", 3.0))))) :
		path.append(point + miter);
		return;
	path.append(point + a);
	if (outer && join == 0) :
		append_arc(path, point, a, turn);
	path.append(point + b);

static func append_arc(path : PackedVector2Array, center : Vector2, start : Vector2, angle : float) -> void :
	var steps : int = clampi(ceili(absf(angle) * sqrt(maxf(1.0, start.length()))), 3, 32);
	for i in range(1, steps) :
		path.append(center + start.rotated(angle * i / steps));

