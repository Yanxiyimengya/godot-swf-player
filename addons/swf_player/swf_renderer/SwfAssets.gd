@tool
extends RefCounted;

const Geometry = preload("SwfGeometry.gd");
const Timeline = preload("../swf_phaser/SwfTimeline.gd");
const FillShader : Shader = preload("shaders/SwfFill.gdshader");
const BatchShader : Shader = preload("shaders/SwfBatch.gdshader");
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
var batch_materials : Dictionary = {};
var combined_meshes : Dictionary = {};
var _sample_frame : int = -1;
var _timeline_samples : Dictionary = {};
var _entry_frame : int = -1;
var _render_entries : Dictionary = {};

func _init(movie : SwfFilm) -> void :
	film = movie;

func clear_caches() -> void :
	static_meshes.clear();
	morph_meshes.clear();
	materials.clear();
	batch_materials.clear();
	combined_meshes.clear();
	_timeline_samples.clear();
	_render_entries.clear();

func cached_entries(key : Array) -> Variant :
	var host_frame : int = Engine.get_process_frames();
	if (_entry_frame != host_frame) :
		_entry_frame = host_frame;
		_render_entries.clear();
	return _render_entries.get(key);

func cache_entries(key : Array, entries : Array) -> void :
	if (_render_entries.size() < 128) :
		_render_entries[key] = entries;

func sample(clip : Animation, layout : Dictionary, frame : int, rate : float) -> Dictionary :
	# Only share read-only, non-interpolated samples within one host frame.
	var host_frame : int = Engine.get_process_frames();
	if (_sample_frame != host_frame) :
		_sample_frame = host_frame;
		_timeline_samples.clear();
	var key : Array = [clip, frame, rate];
	if (!_timeline_samples.has(key)) :
		var states : Dictionary = Timeline.sample(clip, layout, frame / rate);
		for state : Dictionary in states.values() :
			state.make_read_only();
		states.make_read_only();
		_timeline_samples[key] = states;
	return _timeline_samples[key];

func batch_mesh(parts : Array) -> ArrayMesh :
	var key : Array = [];
	for part : Dictionary in parts :
		key.append(part.primitives[0].mesh);
		key.append(part.matrix);
	if (combined_meshes.has(key)) :
		return touch(combined_meshes, key);
	var vertices := PackedVector2Array();
	var uvs := PackedVector2Array();
	for part : Dictionary in parts :
		var primitive : Dictionary = part.primitives[0];
		var fill : Dictionary = primitive.fill;
		var bitmap : Texture2D = film.images.get(fill.get("bitmap", -1));
		var uv_matrix : Transform2D = fill.matrix.affine_inverse() if int(fill.type) >= 64 && !part.mask_only else Transform2D.IDENTITY;
		var info : Dictionary = bitmap_info(bitmap);
		for vertex : Vector2 in primitive.vertices :
			vertices.append(part.matrix * vertex);
			var uv : Vector2 = (uv_matrix * vertex) / bitmap.get_size() if bitmap != null else Vector2.ZERO;
			if (primitive.get("atlas_uv", false)) :
				var region : Vector4 = info.region;
				uv = Vector2(region.x, region.y) + uv * Vector2(region.z, region.w);
			uvs.append(uv);
	var arrays : Array = [];
	arrays.resize(Mesh.ARRAY_MAX);
	arrays[Mesh.ARRAY_VERTEX] = vertices;
	arrays[Mesh.ARRAY_TEX_UV] = uvs;
	var mesh := ArrayMesh.new();
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_2D_VERTICES);
	combined_meshes[key] = mesh;
	trim(combined_meshes, MORPH_CACHE_LIMIT);
	return mesh;

func bitmap_info(bitmap : Texture2D) -> Dictionary :
	if (bitmap is AtlasTexture) :
		var region : Rect2 = bitmap.region;
		var size : Vector2 = bitmap.atlas.get_size();
		return {"texture": bitmap.atlas, "region": Vector4(region.position.x / size.x, region.position.y / size.y, region.size.x / size.x, region.size.y / size.y)};
	return {"texture": bitmap, "region": Vector4(0, 0, 1, 1)};

func bitmap_material(primitive : Dictionary, mult : Color, add : Color) -> ShaderMaterial :
	var fill : Dictionary = primitive.fill;
	var info : Dictionary = bitmap_info(film.images.get(fill.bitmap));
	var region : Vector4 = Vector4(0, 0, 1, 1) if primitive.get("atlas_uv", false) else info.region;
	var key : Array = [fill.type, info.texture, region, mult, add];
	if (batch_materials.has(key)) :
		return touch(batch_materials, key);
	var material := ShaderMaterial.new();
	material.shader = BatchShader;
	material.set_shader_parameter("fill_type", fill.type);
	material.set_shader_parameter("bitmap_region", region);
	material.set_shader_parameter("color_multiply", Vector4(mult.r, mult.g, mult.b, mult.a));
	material.set_shader_parameter("color_add", Vector4(add.r, add.g, add.b, add.a));
	var names : Array = ["bitmap_smooth_repeat", "bitmap_smooth", "bitmap_sharp_repeat", "bitmap_sharp"];
	material.set_shader_parameter(names[int(fill.type) - 64], info.texture);
	batch_materials[key] = material;
	trim(batch_materials, MATERIAL_CACHE_LIMIT);
	return material;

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
	fill = interpolate_fill(fill, ratio);
	var atlas_uv : bool = false;
	var bitmap : Texture2D = film.images.get(fill.get("bitmap", -1));
	if (bitmap is AtlasTexture && absf(fill.matrix.determinant()) > 0.00000001) :
		atlas_uv = true;
		var inverse : Transform2D = fill.matrix.affine_inverse();
		for vertex : Vector2 in vertices :
			var uv : Vector2 = inverse * vertex;
			if (uv.x < 0.0 || uv.y < 0.0 || uv.x > bitmap.get_width() || uv.y > bitmap.get_height()) :
				atlas_uv = false;
				break;
	var arrays : Array = [];
	arrays.resize(Mesh.ARRAY_MAX);
	arrays[Mesh.ARRAY_VERTEX] = vertices;
	var mesh : ArrayMesh = ArrayMesh.new();
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_2D_VERTICES);
	var box : AABB = mesh.get_aabb();
	out.append({"mesh": mesh, "bounds": Rect2(Vector2(box.position.x, box.position.y), Vector2(box.size.x, box.size.y)),
		"vertices": vertices, "fill": fill, "atlas_uv": atlas_uv});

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
					var info : Dictionary = bitmap_info(texture);
					mat.set_shader_parameter(names[type - 64], info.texture);
					mat.set_shader_parameter("bitmap_region", info.region);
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
