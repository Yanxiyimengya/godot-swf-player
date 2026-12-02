@tool
extends RefCounted;

const Geometry = preload("SwfGeometry.gd");
const FillShader : Shader = preload("shaders/SwfFill.gdshader");
const GRADIENT_RANGE : float = 819.2;
const MORPH_CACHE_LIMIT : int = 128;
const MATERIAL_CACHE_LIMIT : int = 768;

# Weak entries do not keep a film, its meshes or textures alive after playback.
static var _shared : Dictionary = {};

static func acquire(movie : SwfFilm) -> RefCounted :
	var id : int = movie.get_instance_id();
	if (_shared.has(id)) :
		var existing : RefCounted = _shared[id].get_ref();
		if (existing != null) :
			return existing;
	for key : int in _shared.keys() :
		if (_shared[key].get_ref() == null) :
			_shared.erase(key);
	var result := new(movie);
	_shared[id] = weakref(result);
	return result;

var film : SwfFilm;
var static_meshes : Dictionary = {};
var morph_meshes : Dictionary = {};
var materials : Dictionary = {};

func _init(movie : SwfFilm) -> void :
	film = movie;

func clear_caches() -> void :
	static_meshes.clear();
	morph_meshes.clear();
	materials.clear();

func primitives(character : int, ratio : int, screen_matrix : Transform2D) -> Array :
	if (film.shapes.has(character)) :
		var shape : Dictionary = film.shapes[character];
		var morph : bool = ! shape.end.is_empty();
		var device : bool = shape.get("device_strokes", false);
		var metric : Transform2D = stroke_metric(screen_matrix, shape.get("pixel_hint", false)) if device else Transform2D.IDENTITY;
		var key : Array = [character, ratio if morph else 0, metric];
		var cache : Dictionary = morph_meshes if morph || device else static_meshes;
		if (cache.has(key)) :
			return touch(cache, key);
		var result : Array = [];
		for batch : Dictionary in Geometry.build(shape, ratio / 65535.0, metric) :
			append_primitive(result, batch.vertices, batch.fill, ratio / 65535.0);
		cache[key] = result;
		if (morph || device) :
			trim(cache, MORPH_CACHE_LIMIT);
		return result;
	if (film.images.has(character)) :
		var key : Vector2i = Vector2i(character, 0);
		if (! static_meshes.has(key)) :
			var size : Vector2 = film.images[character].get_size();
			var result : Array = [];
			append_primitive(result, PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0), size,
				Vector2.ZERO, size, Vector2(0, size.y)]),
				{"type": 65, "matrix": Transform2D.IDENTITY, "bitmap": character}, 0.0);
			static_meshes[key] = result;
		return static_meshes[key];
	return [];

static func stroke_metric(matrix : Transform2D, pixel_hint : bool) -> Transform2D :
	var sample : Vector2 = Vector2.ONE / 256.0;
	var x : Vector2 = matrix.x.snapped(sample);
	var y : Vector2 = matrix.y.snapped(sample);
	if (absf(x.cross(y)) < 0.00000001) :
		x = matrix.x;
		y = matrix.y;
		if (absf(x.cross(y)) < 0.00000001) :
			return Transform2D.IDENTITY;
	var origin : Vector2 = Vector2.ZERO;
	if (pixel_hint) :
		origin = matrix.origin.posmod(1.0).snapped(Vector2.ONE / 64.0);
	return Transform2D(x, y, origin);

func append_primitive(out : Array, vertices : PackedVector2Array, fill : Dictionary, ratio : float) -> void :
	var arrays : Array = [];
	arrays.resize(Mesh.ARRAY_MAX);
	arrays[Mesh.ARRAY_VERTEX] = vertices;
	var mesh : ArrayMesh = ArrayMesh.new();
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_2D_VERTICES);
	var box : AABB = mesh.get_aabb();
	out.append({"mesh": mesh, "bounds": Rect2(Vector2(box.position.x, box.position.y), Vector2(box.size.x, box.size.y)),
		"fill": interpolate_fill(fill, ratio)});

func material(primitive : Dictionary, mult : Color, add : Color, mask : bool) -> ShaderMaterial :
	# A mesh ID unnecessarily splits materials with identical immutable fills.
	var key : Array = [mask] if mask else [primitive.fill, mult, add];
	if (materials.has(key)) :
		return touch(materials, key);
	var mat : ShaderMaterial = ShaderMaterial.new();
	mat.shader = FillShader;
	mat.set_shader_parameter("mask_only", mask);
	if (! mask) :
		var fill : Dictionary = primitive.fill;
		var type : int = fill.type;
		mat.set_shader_parameter("fill_type", type);
		mat.set_shader_parameter("color_multiply", Vector4(mult.r, mult.g, mult.b, mult.a));
		mat.set_shader_parameter("color_add", Vector4(add.r, add.g, add.b, add.a));
		if (type == 0) :
			mat.set_shader_parameter("solid_color", fill.color);
		else :
			var matrix : Transform2D = fill.matrix;
			if (absf(matrix.determinant()) <= 0.00000001) :
				matrix = Transform2D.IDENTITY;
			var inverse : Transform2D = matrix.affine_inverse();
			if (type < 64) :
				inverse = inverse.scaled(Vector2.ONE / GRADIENT_RANGE);
			mat.set_shader_parameter("fill_x", inverse.x);
			mat.set_shader_parameter("fill_y", inverse.y);
			mat.set_shader_parameter("fill_origin", inverse.origin);
			if (type >= 64) :
				var texture : Texture2D = film.images.get(fill.bitmap);
				if (texture == null) :
					mat.set_shader_parameter("fill_type", 0);
					mat.set_shader_parameter("solid_color", Color.TRANSPARENT);
				else :
					var names : Array = ["bitmap_smooth_repeat", "bitmap_smooth", "bitmap_sharp_repeat", "bitmap_sharp"];
					mat.set_shader_parameter(names[type - 64], texture);
					mat.set_shader_parameter("bitmap_size", texture.get_size());
			else :
				var offsets : PackedFloat32Array = fill.offsets.duplicate();
				var colors : PackedColorArray = fill.colors.duplicate();
				mat.set_shader_parameter("stop_count", offsets.size());
				offsets.resize(16);
				colors.resize(16);
				mat.set_shader_parameter("offsets", offsets);
				mat.set_shader_parameter("stops", colors);
				mat.set_shader_parameter("spread", fill.spread);
				mat.set_shader_parameter("linear_rgb", fill.interpolation == 1);
				mat.set_shader_parameter("focal_point", fill.get("focal", 0.0));
	materials[key] = mat;
	trim(materials, MATERIAL_CACHE_LIMIT);
	return mat;

static func interpolate_fill(fill : Dictionary, ratio : float) -> Dictionary :
	if (! fill.has("end_color") && ! fill.has("end_matrix")) :
		return fill;
	var result : Dictionary = fill.duplicate();
	if (fill.has("end_color")) :
		result.color = fill.color.lerp(fill.end_color, ratio);
	if (fill.has("end_matrix")) :
		var a : Transform2D = fill.matrix;
		var b : Transform2D = fill.end_matrix;
		result.matrix = Transform2D(a.x.lerp(b.x, ratio), a.y.lerp(b.y, ratio), a.origin.lerp(b.origin, ratio));
	if (fill.has("end_colors")) :
		var offsets : PackedFloat32Array = fill.offsets.duplicate();
		var colors : PackedColorArray = fill.colors.duplicate();
		for i in offsets.size() :
			offsets[i] = lerpf(offsets[i], fill.end_offsets[i], ratio);
			colors[i] = colors[i].lerp(fill.end_colors[i], ratio);
		result.offsets = offsets;
		result.colors = colors;
	if (fill.has("end_focal")) :
		result.focal = lerpf(fill.focal, fill.end_focal, ratio);
	return result;

static func touch(cache : Dictionary, key : Variant) -> Variant :
	var value : Variant = cache[key];
	cache.erase(key);
	cache[key] = value;
	return value;

static func trim(cache : Dictionary, max_count : int) -> void :
	if (cache.size() > max_count) :
		cache.erase(cache.keys()[0]);
