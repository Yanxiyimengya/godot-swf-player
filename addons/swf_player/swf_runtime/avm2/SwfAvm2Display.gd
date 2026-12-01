@tool
extends RefCounted;

const OBJECT_LIMIT : int = 8192;
const RECTANGLE_LIMIT : int = 8192;
const MAX_DEPTH : int = 128;

var revision : int = 0;
var _nodes : Dictionary[int, Dictionary] = {};
var _next_id : int = 0;
var _rectangle_count : int = 0;

func attach(object : Dictionary) -> Error :
	if (object.has("display_id")) :
		return OK;
	if (_nodes.size() >= OBJECT_LIMIT) :
		return ERR_OUT_OF_MEMORY;
	object.display_id = _next_id;
	_next_id += 1;
	object.children = [];
	object.rectangles = [];
	object.parent_id = -1;
	object.position = Vector2.ZERO;
	_nodes[object.display_id] = object;
	return OK;

func add_child(parent : Dictionary, child : Dictionary) -> Error :
	if (!parent.has("display_id") || !child.has("display_id")) :
		return ERR_INVALID_PARAMETER;
	var ancestor : int = parent.display_id;
	var depth : int = 0;
	while ancestor >= 0 :
		if (ancestor == child.display_id || depth >= MAX_DEPTH) :
			return ERR_INVALID_PARAMETER;
		ancestor = _nodes[ancestor].parent_id;
		depth += 1;
	if (child.parent_id >= 0) :
		_nodes[child.parent_id].children.erase(child.display_id);
	child.parent_id = parent.display_id;
	parent.children.append(child.display_id);
	revision += 1;
	return OK;

func remove_child(parent : Dictionary, child_id : int) -> void :
	if (parent.children.has(child_id)) :
		parent.children.erase(child_id);
		_nodes[child_id].parent_id = -1;
		revision += 1;

func move(object : Dictionary, axis : String, value : float) -> void :
	var position : Vector2 = object.position;
	if (axis == "x") :
		position.x = value;
	else :
		position.y = value;
	if (object.position != position) :
		object.position = position;
		revision += 1;

func graphics(id : int, method : String, args : Array) -> Error :
	var object : Dictionary = _nodes[id];
	match method :
		"beginFill" :
			if (args.is_empty() || args.size() > 2 || !_number(args[0]) || (args.size() == 2 && !_number(args[1]))) :
				return ERR_INVALID_PARAMETER;
			var rgb : int = int(args[0]) & 0xffffff;
			var alpha : float = clampf(float(args[1]), 0.0, 1.0) if args.size() > 1 else 1.0;
			object.fill = Color.hex((rgb << 8) | roundi(alpha * 255.0));
		"endFill" :
			object.erase("fill");
		"clear" :
			_rectangle_count -= object.rectangles.size();
			object.rectangles.clear();
			revision += 1;
		"drawRect" :
			if (args.size() != 4) :
				return ERR_INVALID_PARAMETER;
			for value : Variant in args :
				if (!_number(value)) :
					return ERR_INVALID_PARAMETER;
			if (object.has("fill")) :
				if (_rectangle_count >= RECTANGLE_LIMIT) :
					return ERR_OUT_OF_MEMORY;
				var rectangle := Rect2(float(args[0]), float(args[1]), float(args[2]), float(args[3])).abs();
				object.rectangles.append({"rect": rectangle, "color": object.fill});
				_rectangle_count += 1;
				revision += 1;
		_ :
			return ERR_UNAVAILABLE;
	return OK;

func node(id : int) -> Dictionary :
	return _nodes.get(id, {});

func sweep(live : Dictionary) -> void :
	for id : int in _nodes.keys() :
		if (!live.has(id)) :
			_rectangle_count -= _nodes[id].rectangles.size();
			_nodes.erase(id);

func hit(document : Dictionary, point : Vector2) -> int :
	if (!document.has("display_id")) :
		return -1;
	return _hit(document, point, 0);

func attached_ids(document : Dictionary) -> Array[int] :
	var ids : Array[int] = [];
	if (document.has("display_id")) :
		_collect_ids(document.display_id, 0, ids);
	return ids;

func _collect_ids(id : int, depth : int, ids : Array[int]) -> void :
	if (depth >= MAX_DEPTH) :
		return;
	ids.append(id);
	for child : int in _nodes[id].children :
		_collect_ids(child, depth + 1, ids);

func _hit(object : Dictionary, point : Vector2, depth : int) -> int :
	if (depth >= MAX_DEPTH) :
		return -1;
	point -= object.position;
	for index : int in range(object.children.size() - 1, -1, -1) :
		var target : int = _hit(_nodes[object.children[index]], point, depth + 1);
		if (target >= 0) :
			return target;
	for entry : Dictionary in object.rectangles :
		if (entry.color.a > 0.0 && entry.rect.has_point(point)) :
			return object.display_id;
	return -1;

func rectangles(document : Dictionary) -> Array[Dictionary] :
	var output : Array[Dictionary] = [];
	if (document.has("display_id")) :
		_collect(document, Vector2.ZERO, 0, output);
	return output;

func _collect(object : Dictionary, origin : Vector2, depth : int, output : Array[Dictionary]) -> void :
	if (depth >= MAX_DEPTH) :
		return;
	var entries : Array[Dictionary] = [];
	origin += object.position;
	if (object.has("bitmap_ref")) :
		entries.append({"bitmap_ref": object.bitmap_ref, "position": origin});
	if (object.get("text_field", false)) :
		var properties : Dictionary = object.properties;
		if (!str(properties.text).is_empty()) :
			var size : int = clampi(int(properties.get("size", 12)), 1, 512);
			var width : float = maxf(0.0, float(properties.width));
			var height : float = maxf(0.0, float(properties.height));
			if (properties.autoSize != "none") :
				width = ThemeDB.fallback_font.get_string_size(str(properties.text), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + 4.0;
				height = ThemeDB.fallback_font.get_height(size) + 4.0;
			var color : Color = Color.hex(((int(properties.textColor) & 0xffffff) << 8) | 255);
			entries.append({"text": str(properties.text), "rect": Rect2(origin, Vector2(width, height)),
				"size": size, "color": color, "align": properties.get("align", "left")});
	for entry : Dictionary in object.rectangles :
		var rectangle : Rect2 = entry.rect;
		rectangle.position += origin;
		entries.append({"rect": rectangle, "color": entry.color});
	for child : int in object.children :
		_collect(_nodes[child], origin, depth + 1, entries);
	var filters : Array = object.get("render_filters", []);
	if (!entries.is_empty() && !filters.is_empty()) :
		output.append({"children": entries, "filters": filters});
	else :
		output.append_array(entries);

static func _number(value : Variant) -> bool :
	return (value is float || value is int) && is_finite(float(value));
