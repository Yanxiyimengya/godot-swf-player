@tool
extends RefCounted;

const Assets = preload("SwfAssets.gd");
const CompositeShader : Shader = preload("shaders/SwfComposite.gdshader");
const BlendShader : Shader = preload("shaders/SwfBlend.gdshader");
const FilterShader : Shader = preload("shaders/SwfFilter.gdshader");
const MAX_TEXTURE_SIDE : int = 4096;
const TARGET_SIZE_STEP : int = 16;
const TARGET_SHRINK_MARGIN : float = 4.0;

class PrimitiveBatch :
	var material : ShaderMaterial;
	var parts : Array = [];
	var vertex_count : int = 0;

class DrawTarget :
	var viewport : SubViewport;
	var canvas : RID;
	var bounds : Rect2 = Rect2();
	var transform : Transform2D = Transform2D.IDENTITY;
	var items : Array[RID] = [];
	var cursor : int = 0;
	var order : int = 0;
	var materials : Array[ShaderMaterial] = [];
	var material_cursor : int = 0;
	var commands : Array = [];

	func start() -> void :
		cursor = 0;
		order = 0;
		material_cursor = 0;

	func next_material(shader : Shader) -> ShaderMaterial :
		if (material_cursor == materials.size()) :
			materials.append(ShaderMaterial.new());
		var material : ShaderMaterial = materials[material_cursor];
		material_cursor += 1;
		if (material.shader != shader) :
			material.shader = shader;
		return material;

	func next_item() -> RID :
		if (cursor == items.size()) :
			var created : RID = RenderingServer.canvas_item_create();
			RenderingServer.canvas_item_set_parent(created, canvas);
			items.append(created);
			commands.append([]);
		var item : RID = items[cursor];
		cursor += 1;

		RenderingServer.canvas_item_set_draw_index(item, order);
		RenderingServer.canvas_item_set_visible(item, true);
		order += 1;
		return item;

	func prepare(item : RID, signature : Array) -> bool :
		var index : int = cursor - 1;
		if (commands[index] == signature) :
			return false;
		commands[index] = signature;
		RenderingServer.canvas_item_clear(item);
		RenderingServer.canvas_item_set_copy_to_backbuffer(item, false, Rect2());
		return true;

	func copy_backdrop(rect : Rect2) -> void :
		var item : RID = next_item();
		if (!prepare(item, ["backdrop", transform * rect])) :
			return;
		RenderingServer.canvas_item_set_transform(item, Transform2D.IDENTITY);
		RenderingServer.canvas_item_set_material(item, RID());
		RenderingServer.canvas_item_set_copy_to_backbuffer(item, true, transform * rect);

	func finish() -> void :
		for index in range(cursor, items.size()) :
			RenderingServer.canvas_item_set_visible(items[index], false);

	func release() -> void :
		for item : RID in items :
			RenderingServer.free_rid(item);
		items.clear();
		commands.clear();
		materials.clear();
		if (is_instance_valid(viewport)) :
			viewport.queue_free();

var assets : Assets;
var batching_enabled : bool = true;
var owner : Node2D;
var pixel_scale : Vector2 = Vector2.ONE;
var root : DrawTarget = DrawTarget.new();
var passes : Array[DrawTarget] = [];
var order : Array[DrawTarget] = [];
var previous_pass : RID;
var pass_cursor : int = 0;
var content_bounds : Rect2;
var drawing_suppressed : bool = false;
var frame_refs : Array[Resource] = [];
var composite : ShaderMaterial;
var blend_materials : Dictionary = {};
var ramps : Dictionary = {};

func _init(node : Node2D, library : Assets) -> void :
	owner = node;
	assets = library;
	root.canvas = node.get_canvas_item();
	composite = ShaderMaterial.new();
	composite.shader = CompositeShader;

func release() -> void :
	root.release();
	for target : DrawTarget in passes :
		target.release();
	passes.clear();
	order.clear();
	frame_refs.clear();

func render(entries : Array, stage : Rect2, clip_to_stage : bool, background : Color,
		display_transform : Transform2D = Transform2D.IDENTITY, should_crop : bool = false, crop : Rect2 = Rect2(), clip_uv : bool = false, visible_region : Rect2 = Rect2()) -> void :
	var bounds : Rect2;
	if (should_crop) :
		bounds = crop_target_bounds(stage, crop, clip_to_stage, clip_uv);
	else :
		bounds = bounds_of(entries);
		if (background.a > 0.0) :
			bounds = bounds.merge(stage) if bounds.has_area() else stage;
	if (suppress_if_outside(bounds, display_transform, visible_region)) :
		return;
	root.start();
	pass_cursor = 0;
	order.clear();
	frame_refs.clear();
	if (should_crop || needs_backdrop(entries)) :
		if (bounds.has_area()) :
			var view : DrawTarget = acquire(bounds);
			draw_background(view, stage, background);
			draw_entries(view, entries);
			complete(view);
			draw_texture(root, view, composite, crop if should_crop else Rect2(), clip_uv);
	else :
		draw_background(root, stage, background);
		draw_entries(root, entries);
	root.finish();
	# 按依赖顺序绘制离屏通道
	previous_pass = RID();
	for target : DrawTarget in order :
		var next : RID = target.viewport.get_viewport_rid();
		if (previous_pass.is_valid()) :
			RenderingServer.viewport_set_parent_viewport(previous_pass, next);
		previous_pass = next;
	if (previous_pass.is_valid()) :
		RenderingServer.viewport_set_parent_viewport(previous_pass, owner.get_viewport().get_viewport_rid());
	for i in range(pass_cursor, passes.size()) :
		passes[i].viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED;

static func crop_target_bounds(stage : Rect2, crop : Rect2, clip_to_stage : bool, clip_uv : bool) -> Rect2 :
	return crop.grow(1.0).intersection(stage) if ! clip_uv && ! clip_to_stage && crop.has_area() else crop;

func suppress_if_outside(bounds : Rect2, display_transform : Transform2D, visible_region : Rect2) -> bool :
	root.transform = display_transform;
	content_bounds = bounds.grow(2.0) if bounds.has_area() else bounds;
	var outside : bool = is_outside(visible_region);
	if (outside && ! drawing_suppressed) :
		root.start();
		root.finish();
		pass_cursor = 0;
		order.clear();
		frame_refs.clear();
		for target : DrawTarget in passes :
			target.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED;
	drawing_suppressed = outside;
	return outside;

func is_outside(visible_region : Rect2) -> bool :
	return visible_region.has_area() && content_bounds.has_area() && ! visible_region.intersects(content_bounds);

func needs_backdrop(entries : Array) -> bool :
	for entry : Dictionary in entries :
		var blend : int = entry.get("blend", 0);
		if (blend >= 3 && blend <= 14) :
			return true;
	return false;

func update_pixel_scale(value : Vector2) -> bool :
	if (pixel_scale.is_equal_approx(value)) :
		return false;
	pixel_scale = value;
	for i : int in pass_cursor :
		var target : DrawTarget = passes[i];
		if (target_size(target.bounds, target.viewport.size) != target.viewport.size) :
			return true;
	return false;

func target_size(bounds : Rect2, current : Vector2i) -> Vector2i :
	var pixels : Vector2 = bounds.size * pixel_scale;
	var longest : float = maxf(pixels.x, pixels.y);
	if (longest > MAX_TEXTURE_SIDE) :
		pixels *= MAX_TEXTURE_SIDE / longest;
	return Vector2i(target_axis(pixels.x, current.x), target_axis(pixels.y, current.y));

func target_axis(pixels : float, current : int) -> int :
	var requested : int = clampi(ceili(pixels / TARGET_SIZE_STEP) * TARGET_SIZE_STEP, 2, MAX_TEXTURE_SIDE);
	# 缩小留出余量，避免在分档边界反复分配
	if (requested < current && pixels > current - TARGET_SIZE_STEP - TARGET_SHRINK_MARGIN) :
		return current;
	return requested;

func acquire(bounds : Rect2) -> DrawTarget :
	var create : bool = pass_cursor == passes.size();
	var target : DrawTarget;
	if (create) :
		target = DrawTarget.new();
		target.viewport = SubViewport.new();
		target.viewport.world_2d = World2D.new();
		target.viewport.disable_3d = true;
		target.viewport.transparent_bg = true;
		target.viewport.gui_disable_input = true;
		target.viewport.handle_input_locally = false;
		target.viewport.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR;
		target.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED;
		target.canvas = target.viewport.world_2d.canvas;
		passes.append(target);
	else :
		target = passes[pass_cursor];
	pass_cursor += 1;
	target.start();
	target.bounds = bounds;
	var current : Vector2i = target.viewport.size;
	var dimensions : Vector2i = target_size(bounds, Vector2i.ZERO if create else current);
	if (dimensions != current) :
		target.viewport.size = dimensions;
	if (create) :
		owner.add_child(target.viewport, false, Node.INTERNAL_MODE_BACK);
	var factor : Vector2 = Vector2(dimensions) / bounds.size;
	target.transform = Transform2D(Vector2(factor.x, 0), Vector2(0, factor.y), -bounds.position * factor);
	return target;

func complete(target : DrawTarget) -> void :
	target.finish();
	target.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE;
	order.append(target);

func draw_background(target : DrawTarget, rect : Rect2, color : Color) -> void :
	if (color.a <= 0.0 || ! rect.has_area()) :
		return;
	var item : RID = target.next_item();
	if (!target.prepare(item, ["background", rect, color, target.transform])) :
		return;
	RenderingServer.canvas_item_set_material(item, RID());
	RenderingServer.canvas_item_set_transform(item, target.transform);
	RenderingServer.canvas_item_add_rect(item, rect, color);

func draw_entries(target : DrawTarget, entries : Array) -> void :
	if (!batching_enabled) :
		for entry : Dictionary in entries :
			if (!entry.bounds.has_area()) :
				continue;
			if (entry.has("primitives")) :
				draw_primitives(target, entry);
			else :
				draw_group(target, entry);
		return;
	var batch := PrimitiveBatch.new();
	for entry : Dictionary in entries :
		if (!entry.bounds.has_area()) :
			continue;
		if (!entry.has("primitives")) :
			flush_batch(target, batch);
			draw_group(target, entry);
			continue;
		for primitive : Dictionary in entry.primitives :
			var type : int = primitive.fill.type;
			var bitmap : Texture2D = assets.film.images.get(primitive.fill.get("bitmap", -1));
			var eligible : bool = primitive.vertices.size() <= 8192 && (entry.mask_only || type == 0 || (type >= 64 && bitmap != null && absf(primitive.fill.matrix.determinant()) > 0.00000001));
			var single : Dictionary = entry.duplicate();
			single.primitives = [primitive];
			if (!eligible) :
				flush_batch(target, batch);
				draw_primitives(target, single);
				continue;
			var material : ShaderMaterial = (assets.bitmap_material(primitive, entry.multiply, entry.add)
				if type >= 64 && !entry.mask_only else assets.material(primitive, entry.multiply, entry.add, entry.mask_only));
			if (batch.material != material || batch.parts.size() >= 64 || batch.vertex_count + primitive.vertices.size() > 8192) :
				flush_batch(target, batch);
			batch.material = material;
			batch.parts.append(single);
			batch.vertex_count += primitive.vertices.size();
	flush_batch(target, batch);

func flush_batch(target : DrawTarget, batch : PrimitiveBatch) -> void :
	if (batch.parts.is_empty()) :
		return;
	if (batch.parts.size() == 1) :
		draw_primitives(target, batch.parts[0]);
	else :
		var mesh : ArrayMesh = assets.batch_mesh(batch.parts);
		var item : RID = target.next_item();
		if (target.prepare(item, ["mesh", mesh.get_rid(), batch.material.get_rid(), target.transform])) :
			RenderingServer.canvas_item_set_transform(item, target.transform);
			RenderingServer.canvas_item_set_material(item, batch.material.get_rid());
			RenderingServer.canvas_item_add_mesh(item, mesh.get_rid());
		frame_refs.append(mesh);
		frame_refs.append(batch.material);
	batch.parts.clear();
	batch.vertex_count = 0;
	batch.material = null;

func draw_primitives(target : DrawTarget, entry : Dictionary) -> void :
	var matrix : Transform2D = target.transform * entry.matrix;
	for primitive : Dictionary in entry.primitives :
		var material : ShaderMaterial = assets.material(primitive, entry.multiply, entry.add, entry.mask_only);
		var mesh : ArrayMesh = primitive.mesh;
		frame_refs.append(material);
		frame_refs.append(mesh);
		var item : RID = target.next_item();
		if (!target.prepare(item, ["mesh", mesh.get_rid(), material.get_rid(), matrix])) :
			continue;
		RenderingServer.canvas_item_set_transform(item, matrix);
		RenderingServer.canvas_item_set_material(item, material.get_rid());
		RenderingServer.canvas_item_add_mesh(item, mesh.get_rid());

func draw_group(target : DrawTarget, entry : Dictionary) -> void :
	var blend : int = entry.blend;
	var bounds : Rect2 = entry.bounds.grow(1.0);
	if (blend == 11 && target.bounds.has_area()) :
		bounds = target.bounds;
	else :
		bounds = Rect2(bounds.position.floor(), bounds.end.ceil() - bounds.position.floor());
	var source : DrawTarget = acquire(bounds);
	draw_background(source, entry.get("background_bounds", entry.bounds), entry.background);
	draw_entries(source, entry.children);
	complete(source);
	for filter : Dictionary in entry.filters :
		source = apply_filter(source, filter);
	for mask : Dictionary in entry.masks :
		var stencil : DrawTarget = acquire(bounds);
		draw_entries(stencil, [mask]);
		complete(stencil);
		var masked : DrawTarget = acquire(bounds);
		var material : ShaderMaterial = masked.next_material(CompositeShader);
		material.set_shader_parameter("use_mask", true);
		material.set_shader_parameter("mask_texture", stencil.viewport.get_texture());
		draw_texture(masked, source, material);
		complete(masked);
		source = masked;
	var material : ShaderMaterial = composite;
	if (blend >= 3 && blend <= 14) :
		target.copy_backdrop(source.bounds);
		if (! blend_materials.has(blend)) :
			var mode_material : ShaderMaterial = ShaderMaterial.new();
			mode_material.shader = BlendShader;
			mode_material.set_shader_parameter("mode", blend);
			blend_materials[blend] = mode_material;
		material = blend_materials[blend];
	draw_texture(target, source, material);

func draw_texture(target : DrawTarget, source : DrawTarget, material : ShaderMaterial,
		region : Rect2 = Rect2(), clip_uv : bool = false) -> void :
	frame_refs.append(material);
	# 绘制命令完成前保留视口纹理
	var texture : ViewportTexture = source.viewport.get_texture();
	frame_refs.append(texture);
	var item : RID = target.next_item();
	if (!target.prepare(item, ["texture", texture.get_rid(), source.bounds, region, clip_uv, target.transform, material.get_rid()])) :
		return;
	RenderingServer.canvas_item_set_transform(item, target.transform);
	RenderingServer.canvas_item_set_material(item, material.get_rid());
	var filter : RenderingServer.CanvasItemTextureFilter = (RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_DEFAULT if target == root
		else RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_LINEAR);
	RenderingServer.canvas_item_set_default_texture_filter(item, filter);
	if (region.has_area() && region != source.bounds) :
		var factor : Vector2 = Vector2(source.viewport.size) / source.bounds.size;
		var texture_rect : Rect2 = Rect2((region.position - source.bounds.position) * factor, region.size * factor);
		RenderingServer.canvas_item_add_texture_rect_region(item, region, texture.get_rid(),
			texture_rect, Color.WHITE, false, clip_uv);
	else :
		RenderingServer.canvas_item_add_texture_rect(item, source.bounds, texture.get_rid());

func apply_filter(input : DrawTarget, filter : Dictionary) -> DrawTarget :
	var type : int = filter.type;
	if (type == 6) :
		var v : PackedFloat32Array = filter.matrix;
		return filter_pass(input, 6, {"channel_r": Vector4(v[0], v[1], v[2], v[3]),
			"channel_g": Vector4(v[5], v[6], v[7], v[8]), "channel_b": Vector4(v[10], v[11], v[12], v[13]),
			"channel_a": Vector4(v[15], v[16], v[17], v[18]), "channels_add": Vector4(v[4], v[9], v[14], v[19]) / 255.0});
	if (type == 5) :
		var size : Vector2i = filter.size;
		if (size.x < 1 || size.y < 1 || size.x * size.y > 225) :
			return input;
		var kernel : PackedFloat32Array = filter.kernel.duplicate();
		kernel.resize(225);
		return filter_pass(input, 5, {"kernel": kernel, "kernel_size": size,
			"pixel_size": Vector2.ONE / input.bounds.size, "effect_color": filter.color,
			"clamp_edge": filter.clamp_edge, "preserve_alpha": filter.preserve_alpha,
			"divisor": filter.divisor if filter.divisor != 0.0 else 1.0, "bias": filter.bias / 255.0});
	var blurred : DrawTarget = input;
	var radius : Vector2 = filter.blur * 0.5;
	for i in clampi(filter.passes, 0, 8) :
		if (radius.x > 0.01) :
			blurred = blur_pass(blurred, Vector2(radius.x, 0.0));
		if (radius.y > 0.01) :
			blurred = blur_pass(blurred, Vector2(0.0, radius.y));
	if (type == 1) :
		return blurred;
	var params : Dictionary = {"original": input.viewport.get_texture(),
		"offset": filter.get("offset", Vector2.ZERO) / input.bounds.size, "strength": filter.strength,
		"effect_color": filter.get("color", Color.BLACK), "highlight_color": filter.get("highlight", Color.WHITE),
		"inner": filter.inner, "knockout": filter.knockout, "on_top": filter.on_top,
		"composite_source": filter.composite};
	if (type == 4 || type == 7) :
		params.effect_ramp = ramp(filter.colors, filter.ratios);
	return filter_pass(blurred, type, params);

func blur_pass(input : DrawTarget, radius : Vector2) -> DrawTarget :
	var count : int = clampi(ceili((radius * Vector2(input.viewport.size) / input.bounds.size).length()), 1, 16);
	return filter_pass(input, 1, {"blur_step": radius / input.bounds.size / count, "taps": count});

func filter_pass(input : DrawTarget, type : int, parameters : Dictionary) -> DrawTarget :
	var output : DrawTarget = acquire(input.bounds);
	var material : ShaderMaterial = output.next_material(FilterShader);
	material.set_shader_parameter("effect", type);
	for parameter : String in parameters :
		material.set_shader_parameter(parameter, parameters[parameter]);
	draw_texture(output, input, material);
	complete(output);
	return output;

func ramp(colors : PackedColorArray, ratios : PackedFloat32Array) -> GradientTexture1D :
	var key : Array = [colors, ratios];
	if (! ramps.has(key)) :
		var gradient : Gradient = Gradient.new();
		gradient.colors = colors;
		gradient.offsets = ratios;
		var texture : GradientTexture1D = GradientTexture1D.new();
		texture.gradient = gradient;
		ramps[key] = texture;
	return ramps[key];

static func bounds_of(entries : Array) -> Rect2 :
	var bounds : Rect2 = Rect2();
	for entry : Dictionary in entries :
		var part : Rect2 = entry.bounds;
		if (part.has_area()) :
			bounds = bounds.merge(part) if bounds.has_area() else part;
	return bounds;
