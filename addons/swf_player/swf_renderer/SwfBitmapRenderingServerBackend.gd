@tool
class_name SwfBitmapRenderingServerBackend extends SwfBitmapBackend;

## RenderingServer-backed implementation of SwfBitmapBackend.
## Compatible with gl_compatibility (OpenGL), Mobile, and Forward+.
const DrawShader : Shader = preload("shaders/SwfBitmapDraw.gdshader");
const MAX_BITMAP_PIXELS : int = 67108864;
const MIN_GPU_SCRATCH_PIXELS : int = 4096;

var _host : Node;
var _surfaces : Dictionary = {}; # instance_id -> {ref: WeakRef, pixels: int}
var _pixel_budget_used : int = 0;
var _render_parent : RID;
var _pending : Array[Surface] = [];
var _sampled_surfaces : Dictionary = {};
var _sampled_textures : Dictionary = {};
var _retired : Array[Surface] = [];
var _overwrite_shader : Shader;
var _shared_materials : Dictionary = {};
var _white_texture : ImageTexture;
var _is_headless : bool = DisplayServer.get_name() == "headless";
var _gpu_ready : bool = false;

var _profile_enabled : bool = false;
var _profile : Dictionary = {
	"submit_usec": 0, "quads": 0, "readback_usec": 0, "readbacks": 0,
	"forced_draw_usec": 0, "forced_draws": 0, "software_usec": 0, "software_pixels": 0,
	"cpu_usec": 0, "cpu_ops": 0,
};
# Nested host calls (draw_bitmap -> sync_cpu -> _cpu_texture) must be attributed once.
var _profile_depth : int = 0;

func set_profiling(enabled : bool) -> void :
	_profile_enabled = enabled;
	_profile_depth = 0;

func get_profile_snapshot() -> Dictionary :
	return _profile.duplicate();

## Starts a CPU-side bitmap timing scope. Returns the start timestamp for
## _cpu_end(), or 0 when this scope is nested inside another timing scope.
func _cpu_begin() -> int :
	if (!_profile_enabled) :
		return 0;
	_profile_depth += 1;
	return Time.get_ticks_usec() if _profile_depth == 1 else 0;

func _cpu_end(started : int) -> void :
	if (!_profile_enabled) :
		return;
	_profile_depth = maxi(0, _profile_depth - 1);
	if (started != 0) :
		_profile.cpu_usec += Time.get_ticks_usec() - started;
		_profile.cpu_ops += 1;

func attach_host(host : Node) -> void :
	_host = host;
	_gpu_ready = !_is_headless && is_instance_valid(host) && host.is_inside_tree();
	if (_gpu_ready) :
		_render_parent = host.get_viewport().get_viewport_rid();

func set_render_parent(viewport : RID) -> void :
	_render_parent = viewport;

func _gpu_available() -> bool :
	if (_gpu_ready) :
		return true;
	if (!_is_headless && _host != null && is_instance_valid(_host) && _host.is_inside_tree()) :
		_gpu_ready = true;
		return true;
	return false;

func get_pixel_budget_used() -> int :
	_reclaim_dead();
	return _pixel_budget_used;

func _reclaim_dead() -> void :
	var dead_ids : Array = [];
	for sid : int in _surfaces :
		var entry : Dictionary = _surfaces[sid];
		var s : Variant = (entry.ref as WeakRef).get_ref();
		if (s == null || (s as Surface).disposed) :
			dead_ids.append(sid);
	for sid : int in dead_ids :
		var entry : Dictionary = _surfaces[sid];
		_pixel_budget_used = maxi(0, _pixel_budget_used - int(entry.pixels));
		_surfaces.erase(sid);

func create_surface(width : int, height : int, transparent : bool, fill_argb : int) -> Surface :
	var started : int = _cpu_begin();
	if (mini(width, height) < 1 || maxi(width, height) > 8192) :
		_cpu_end(started);
		return null;
	if (width * height > MAX_BITMAP_PIXELS - _pixel_budget_used) :
		_reclaim_dead();
		if (width * height > MAX_BITMAP_PIXELS - _pixel_budget_used) :
			_cpu_end(started);
			return null;
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8);
	if (image == null || image.is_empty()) :
		_cpu_end(started);
		return null;
	image.fill(_pixel_color(fill_argb, transparent));
	var surface : Surface = _register_surface(image, transparent);
	surface.solid_region = Rect2i(0, 0, width, height);
	surface.solid_color = _pixel_color(fill_argb, transparent);
	_cpu_end(started);
	return surface;

func create_from_image(image : Image, transparent : bool = true) -> Surface :
	var started : int = _cpu_begin();
	if (image == null || image.is_empty()) :
		_cpu_end(started);
		return null;
	var w : int = image.get_width();
	var h : int = image.get_height();
	if (w * h > MAX_BITMAP_PIXELS - _pixel_budget_used) :
		_reclaim_dead();
		if (w * h > MAX_BITMAP_PIXELS - _pixel_budget_used) :
			_cpu_end(started);
			return null;
	var copy : Image = image.duplicate();
	if (!transparent && copy.detect_alpha() != Image.ALPHA_NONE) :
		copy.convert(Image.FORMAT_RGB8);
	copy.convert(Image.FORMAT_RGBA8);
	var surface : Surface = _register_surface(copy, transparent);
	_cpu_end(started);
	return surface;

func _register_surface(image : Image, transparent : bool) -> Surface :
	var s := Surface.new();
	s.width = image.get_width();
	s.height = image.get_height();
	s.transparent = transparent;
	s.cpu_image = image;
	s.dirty_state = DirtyState.CPU_DIRTY;
	var px : int = s.width * s.height;
	_pixel_budget_used += px;
	_surfaces[s.get_instance_id()] = {"ref": weakref(s), "pixels": px};
	return s;

func release_surface(surface : Surface) -> void :
	if (surface == null || surface.disposed) :
		return;
	surface.disposed = true;
	var sid : int = surface.get_instance_id();
	if (_surfaces.has(sid)) :
		_pixel_budget_used = maxi(0, _pixel_budget_used - int(_surfaces[sid].pixels));
		_surfaces.erase(sid);
	else :
		_pixel_budget_used = maxi(0, _pixel_budget_used - surface.width * surface.height);
	if (_sampled_surfaces.has(sid)) :
		_retired.append(surface);
		return;
	_pending.erase(surface);
	_free_surface(surface);

func _free_surface(surface : Surface) -> void :
	surface.cpu_image = null;
	surface.cpu_texture = null;
	surface.release_gpu();

func release_all() -> void :
	_finish_gpu_frame();
	var keys : Array = _surfaces.keys();
	for sid : int in keys :
		var entry : Dictionary = _surfaces.get(sid, {});
		var s : Variant = (entry.ref as WeakRef).get_ref() if entry.has("ref") else null;
		if (s is Surface) :
			release_surface(s);
	_surfaces.clear();
	_pixel_budget_used = 0;

func sync_cpu(surface : Surface) -> Image :
	if (surface == null || surface.disposed) :
		return null;
	if (surface.has_pending_ct) :
		_materialize_pending_ct(surface);
	if (surface.dirty_state == DirtyState.GPU_DIRTY && is_instance_valid(surface.gpu_viewport)) :
		var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
		if (_pending.has(surface)) :
			_flush_gpu();
		var readback : Image = surface.gpu_viewport.get_texture().get_image();
		if (readback != null && !readback.is_empty()) :
			readback.convert(Image.FORMAT_RGBA8);
			if (surface.transparent) :
				_unpremultiply(readback);
			surface.cpu_image = readback;
			surface.dirty_state = DirtyState.CPU_DIRTY;
		if (_profile_enabled) :
			_profile.readback_usec += Time.get_ticks_usec() - started;
			_profile.readbacks += 1;
	return surface.cpu_image;

func fill_rect(surface : Surface, rect : Rect2i, argb : int) -> void :
	if (surface == null || surface.disposed || rect.size.x <= 0 || rect.size.y <= 0) :
		return;
	var bounds := Rect2i(0, 0, surface.width, surface.height);
	var region : Rect2i = rect.intersection(bounds);
	if (!region.has_area()) :
		return;
	var col : Color = _pixel_color(argb, surface.transparent);
	if (surface.has_pending_ct) :
		if (region.encloses(surface.pending_ct_rect)) :
			surface.has_pending_ct = false;
		else :
			_materialize_pending_ct(surface);
	if (surface.dirty_state == DirtyState.GPU_DIRTY && _gpu_available()) :
		_gpu_write(surface, region == bounds);
		_gpu_quad(surface, Rect2(region), region, true, null, col);
		surface.solid_region = region;
		surface.solid_color = col;
		return;
	var started : int = _cpu_begin();
	var img : Image = sync_cpu(surface);
	img.fill_rect(region, col);
	surface.dirty_state = DirtyState.CPU_DIRTY;
	surface.solid_region = region;
	surface.solid_color = col;
	_cpu_end(started);

func copy_pixels(dst : Surface, src : Surface, src_rect : Rect2i, dst_pos : Vector2i,
		alpha_src : Surface = null, alpha_pos : Vector2i = Vector2i.ZERO, merge_alpha : bool = false) -> void :
	if (dst == null || src == null || dst.disposed || src.disposed) :
		return;
	var sx : int = src_rect.position.x;
	var sy : int = src_rect.position.y;
	var sw : int = src_rect.size.x;
	var sh : int = src_rect.size.y;
	if (sw <= 0 || sh <= 0) :
		return;
	var cx0 : int = maxi(0, sx);
	var cy0 : int = maxi(0, sy);
	var cx1 : int = mini(src.width, sx + sw);
	var cy1 : int = mini(src.height, sy + sh);
	if (cx1 <= cx0 || cy1 <= cy0) :
		return;
	var dx : int = dst_pos.x + (cx0 - sx);
	var dy : int = dst_pos.y + (cy0 - sy);
	var tx0 : int = maxi(0, dx);
	var ty0 : int = maxi(0, dy);
	var tx1 : int = mini(dst.width, dx + (cx1 - cx0));
	var ty1 : int = mini(dst.height, dy + (cy1 - cy0));
	if (tx1 <= tx0 || ty1 <= ty0) :
		return;
	var cw : int = tx1 - tx0;
	var ch : int = ty1 - ty0;
	var clipped := Rect2i(cx0 + (tx0 - dx), cy0 + (ty0 - dy), cw, ch);
	var target_clip := Rect2i(tx0, ty0, cw, ch);

	var overwrite : bool = !merge_alpha || !src.transparent;
	var replaces_all : bool = overwrite && tx0 == 0 && ty0 == 0 && cw == dst.width && ch == dst.height;
	if (dst.has_pending_ct) :
		if (overwrite && target_clip.encloses(dst.pending_ct_rect)) :
			dst.has_pending_ct = false;
		else :
			_materialize_pending_ct(dst);
	if (alpha_src == null && src != dst && _gpu_available() && mini(dst.width, dst.height) >= 2 &&
			(dst.dirty_state == DirtyState.GPU_DIRTY || (replaces_all && !dst.transparent && src.dirty_state == DirtyState.GPU_DIRTY))) :
		# Keep CPU staging and atlas surfaces on the CPU. A full opaque copy can
		# transfer a rendered back buffer to its presentation surface without readback.
		_gpu_write(dst, replaces_all);
		if (!dst.transparent && !src.has_pending_ct && src.dirty_state != DirtyState.GPU_DIRTY &&
				(!overwrite || !src.transparent) && src.solid_region.size.x == 0) :
			var q_started : int = Time.get_ticks_usec() if _profile_enabled else 0;
			var srect := Rect2(clipped);
			var tex : Texture2D;
			if (src.dirty_state == DirtyState.CPU_DIRTY && src.cpu_texture != null &&
					_sampled_textures.has(src.cpu_texture.get_instance_id()) &&
					cw * ch * 2 < src.width * src.height) :
				tex = ImageTexture.create_from_image(src.cpu_image.get_region(clipped));
				srect.position = Vector2.ZERO;
			else :
				tex = _cpu_texture(src, true);
				_sampled_textures[tex.get_instance_id()] = true;
			dst.gpu_sources.append(tex);
			if (!dst.gpu_batch_item.is_valid() || dst.gpu_batch_smooth || dst.gpu_batch_mat_key != -1) :
				var b_item : RID = _gpu_next_item(dst);
				RenderingServer.canvas_item_set_material(b_item, RID());
				RenderingServer.canvas_item_set_transform(b_item, Transform2D.IDENTITY);
				RenderingServer.canvas_item_set_default_texture_filter(b_item, RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_NEAREST);
				dst.gpu_batch_item = b_item;
				dst.gpu_batch_smooth = false;
				dst.gpu_batch_xform = false;
				dst.gpu_batch_mat_key = -1;
			elif (dst.gpu_batch_xform) :
				RenderingServer.canvas_item_add_set_transform(dst.gpu_batch_item, Transform2D.IDENTITY);
				dst.gpu_batch_xform = false;
			RenderingServer.canvas_item_add_texture_rect_region(dst.gpu_batch_item, Rect2(target_clip), tex.get_rid(), srect, Color.WHITE);
			_profile_quad(q_started);
			dst.solid_region = Rect2i();
			return;
		if (src.has_pending_ct) :
			if (src.pending_ct_rect.encloses(clipped)) :
				var po : Color = src.pending_ct_offset;
				var norm_off := Color(po.r * 0.00392156862745098, po.g * 0.00392156862745098, po.b * 0.00392156862745098, po.a * 0.00392156862745098);
				_gpu_quad(dst, Rect2(target_clip), target_clip, overwrite, src, Color.WHITE, Rect2(clipped), Transform2D.IDENTITY, src.pending_ct_mult, norm_off);
			else :
				_materialize_pending_ct(src);
				_gpu_quad(dst, Rect2(target_clip), target_clip, overwrite, src, Color.WHITE, Rect2(clipped));
		elif (src.solid_region.encloses(clipped)) :
			_gpu_quad(dst, Rect2(target_clip), target_clip, overwrite, null, src.solid_color);
		else :
			_gpu_quad(dst, Rect2(target_clip), target_clip, overwrite, src, Color.WHITE, Rect2(clipped));
		dst.solid_region = Rect2i();
		return;

	var cpu_started : int = _cpu_begin();
	var dst_img : Image = sync_cpu(dst);
	var src_img : Image = sync_cpu(src);
	if (alpha_src != null && !alpha_src.disposed) :
		var a_img : Image = sync_cpu(alpha_src);
		var mask_start : Vector2i = alpha_pos + (clipped.position - src_rect.position);
		var masked : Image = src_img.get_region(clipped);
		var m_bytes : PackedByteArray = masked.get_data();
		var a_w : int = a_img.get_width();
		var a_h : int = a_img.get_height();
		var a_bytes : PackedByteArray = a_img.get_data();
		for y : int in range(ch) :
			var my : int = mask_start.y + y;
			var row_m : int = y * cw * 4;
			if (my < 0 || my >= a_h) :
				for x : int in range(cw) :
					m_bytes[row_m + x * 4 + 3] = 0;
				continue;
			var row_a : int = my * a_w * 4;
			for x : int in range(cw) :
				var mx : int = mask_start.x + x;
				var idx_m : int = row_m + x * 4 + 3;
				if (mx < 0 || mx >= a_w) :
					m_bytes[idx_m] = 0;
				else :
					@warning_ignore("integer_division")
					m_bytes[idx_m] = (m_bytes[idx_m] * a_bytes[row_a + mx * 4 + 3]) / 255;
		masked.set_data(cw, ch, false, Image.FORMAT_RGBA8, m_bytes);
		src_img = masked;
		clipped.position = Vector2i.ZERO;
	elif (src_img == dst_img) :
		src_img = src_img.get_region(clipped);
		clipped.position = Vector2i.ZERO;

	if (merge_alpha && (src.transparent || alpha_src != null)) :
		dst_img.blend_rect(src_img, clipped, target_clip.position);
	else :
		if (!dst.transparent && (src.transparent || alpha_src != null)) :
			src_img = src_img.get_region(clipped);
			src_img.convert(Image.FORMAT_RGB8);
			src_img.convert(Image.FORMAT_RGBA8);
			clipped.position = Vector2i.ZERO;
		dst_img.blit_rect(src_img, clipped, target_clip.position);
	dst.dirty_state = DirtyState.CPU_DIRTY;
	dst.solid_region = Rect2i();
	_cpu_end(cpu_started);

func copy_channel(dst : Surface, src : Surface, src_rect : Rect2i, dst_pos : Vector2i,
		src_channel : int, dst_channel : int) -> void :
	if (dst == null || src == null || dst.disposed || src.disposed || src_rect.size.x <= 0 || src_rect.size.y <= 0) :
		return;
	if (dst_channel == 3 && !dst.transparent) :
		return;
	var cpu_started : int = _cpu_begin();
	var dst_img : Image = sync_cpu(dst);
	var src_img : Image = sync_cpu(src);
	var clipped : Rect2i = src_rect.intersection(Rect2i(0, 0, src.width, src.height));
	var target_rect := Rect2i(dst_pos + clipped.position - src_rect.position, clipped.size);
	var target_clip : Rect2i = target_rect.intersection(Rect2i(0, 0, dst.width, dst.height));
	if (!target_clip.has_area()) :
		_cpu_end(cpu_started);
		return;
	clipped.position += target_clip.position - target_rect.position;
	clipped.size = target_clip.size;
	var src_sub : Image = src_img.get_region(clipped);
	var dst_sub : Image = dst_img.get_region(target_clip);
	var in_bytes : PackedByteArray = src_sub.get_data();
	var out_bytes : PackedByteArray = dst_sub.get_data();
	var total_px : int = target_clip.size.x * target_clip.size.y;
	for i : int in range(total_px) :
		out_bytes[i * 4 + dst_channel] = in_bytes[i * 4 + src_channel];
	dst_sub.set_data(target_clip.size.x, target_clip.size.y, false, Image.FORMAT_RGBA8, out_bytes);
	dst_img.blit_rect(dst_sub, Rect2i(Vector2i.ZERO, target_clip.size), target_clip.position);
	dst.dirty_state = DirtyState.CPU_DIRTY;
	dst.solid_region = Rect2i();
	_cpu_end(cpu_started);

func _materialize_pending_ct(surface : Surface) -> void :
	if (!surface.has_pending_ct) :
		return;
	var region : Rect2i = surface.pending_ct_rect;
	var mult : Color = surface.pending_ct_mult;
	var offset : Color = surface.pending_ct_offset;
	surface.has_pending_ct = false;
	_apply_color_transform_cpu(surface, region, mult, offset);

func color_transform(surface : Surface, rect : Rect2i, mult : Color, offset : Color) -> void :
	if (surface == null || surface.disposed || rect.size.x <= 0 || rect.size.y <= 0) :
		return;
	var bounds := Rect2i(0, 0, surface.width, surface.height);
	var region : Rect2i = rect.intersection(bounds);
	if (!region.has_area()) :
		return;
	if (surface.dirty_state != DirtyState.GPU_DIRTY && _gpu_available()) :
		if (mult == Color.WHITE && offset == Color(0.0, 0.0, 0.0, 0.0)) :
			return;
		if (!surface.has_pending_ct) :
			surface.has_pending_ct = true;
			surface.pending_ct_rect = region;
			surface.pending_ct_mult = mult;
			surface.pending_ct_offset = offset;
			surface.solid_region = Rect2i();
			return;
		if (surface.pending_ct_rect == region) :
			var m1 : Color = surface.pending_ct_mult;
			var o1 : Color = surface.pending_ct_offset;
			surface.pending_ct_mult = Color(m1.r * mult.r, m1.g * mult.g, m1.b * mult.b, m1.a * mult.a);
			surface.pending_ct_offset = Color(o1.r * mult.r + offset.r, o1.g * mult.g + offset.g, o1.b * mult.b + offset.b, o1.a * mult.a + offset.a);
			return;
		_materialize_pending_ct(surface);
		surface.has_pending_ct = true;
		surface.pending_ct_rect = region;
		surface.pending_ct_mult = mult;
		surface.pending_ct_offset = offset;
		surface.solid_region = Rect2i();
		return;
	_apply_color_transform_cpu(surface, region, mult, offset);

func _apply_color_transform_cpu(surface : Surface, region : Rect2i, mult : Color, offset : Color) -> void :
	var cpu_started : int = _cpu_begin();
	var img : Image = sync_cpu(surface);
	var sub : Image = img.get_region(region);
	var pixels : PackedByteArray = sub.get_data();
	var count : int = region.size.x * region.size.y;
	var rm : float = mult.r; var gm : float = mult.g; var bm : float = mult.b; var am : float = mult.a;
	var ra : float = offset.r; var ga : float = offset.g; var ba : float = offset.b; var aa : float = offset.a;
	for i : int in range(count) :
		var o : int = i * 4;
		pixels[o] = clampi(roundi(pixels[o] * rm + ra), 0, 255);
		pixels[o + 1] = clampi(roundi(pixels[o + 1] * gm + ga), 0, 255);
		pixels[o + 2] = clampi(roundi(pixels[o + 2] * bm + ba), 0, 255);
		pixels[o + 3] = clampi(roundi(pixels[o + 3] * am + aa), 0, 255) if surface.transparent else 255;
	sub.set_data(region.size.x, region.size.y, false, Image.FORMAT_RGBA8, pixels);
	img.blit_rect(sub, Rect2i(Vector2i.ZERO, region.size), region.position);
	surface.dirty_state = DirtyState.CPU_DIRTY;
	surface.solid_region = Rect2i();
	_cpu_end(cpu_started);

func draw_bitmap(dst : Surface, src : Surface, matrix : Transform2D, mult : Color, offset : Color,
		blend : String, clip_rect : Variant, smooth : bool) -> Error :
	if (dst == null || src == null || dst.disposed || src.disposed) :
		return ERR_UNAVAILABLE;
	if (!matrix.is_finite()) :
		return ERR_INVALID_PARAMETER;
	if (is_zero_approx(matrix.determinant())) :
		return OK;
	if (!(blend in ["normal", "layer", "add", "multiply", "screen", "subtract", "alpha", "erase"])) :
		return ERR_UNAVAILABLE;
	var limit := Rect2i(0, 0, dst.width, dst.height);
	if (clip_rect is Rect2) :
		var cr : Rect2 = clip_rect;
		if (!cr.is_finite() || cr.size.x <= 0.0 || cr.size.y <= 0.0) :
			return OK;
		var cr_i : Rect2i = _pixel_center_bounds(cr);
		if (cr_i.size.x <= 0 || cr_i.size.y <= 0) :
			return OK;
		limit = limit.intersection(cr_i);
		if (!limit.has_area()) :
			return OK;
	var original := Rect2(Vector2.ZERO, Vector2(src.width, src.height));
	var transformed : Rect2 = (matrix * original).abs();
	if (!transformed.is_finite()) :
		return OK;
	var raster := Rect2i(Vector2i(transformed.position.floor()), Vector2i(transformed.end.ceil() - transformed.position.floor()));
	if (raster.size.x <= 0 || raster.size.y <= 0) :
		return OK;
	var visible : Rect2i = raster.intersection(limit);
	if (!visible.has_area()) :
		return OK;

	var plain : bool = mult == Color.WHITE && offset == Color(0, 0, 0, 0) && blend in ["normal", "layer"];
	var rectilinear : bool = is_zero_approx(matrix.x.y) && is_zero_approx(matrix.y.x);
	var pixel_aligned : bool = transformed.position.is_equal_approx(transformed.position.round()) && transformed.end.is_equal_approx(transformed.end.round());
	var nearest_translation : bool = !smooth && matrix.x == Vector2.RIGHT && matrix.y == Vector2.DOWN;
	# Small transparent text/glyph buffers are commonly read back by copyPixels.
	# Keep those short software draws local to avoid forcing a viewport update for each buffer.
	if (src != dst && blend in ["normal", "layer"] && _gpu_available() && mini(dst.width, dst.height) >= 2 &&
			(!dst.transparent || dst.width * dst.height >= MIN_GPU_SCRATCH_PIXELS || src.dirty_state == DirtyState.GPU_DIRTY) &&
			(dst.dirty_state == DirtyState.GPU_DIRTY || src.dirty_state == DirtyState.GPU_DIRTY || src.has_pending_ct || !plain || !rectilinear || (!pixel_aligned && !nearest_translation))) :
		if (dst.has_pending_ct) :
			_materialize_pending_ct(dst);
		var eff_mult : Color = mult;
		var eff_off : Color = offset;
		if (src.has_pending_ct) :
			if (src.pending_ct_rect.encloses(Rect2i(0, 0, src.width, src.height))) :
				var pm : Color = src.pending_ct_mult;
				var po : Color = src.pending_ct_offset;
				eff_mult = Color(pm.r * mult.r, pm.g * mult.g, pm.b * mult.b, pm.a * mult.a);
				eff_off = Color(po.r * 0.00392156862745098 * mult.r + offset.r, po.g * 0.00392156862745098 * mult.g + offset.g, po.b * 0.00392156862745098 * mult.b + offset.b, po.a * 0.00392156862745098 * mult.a + offset.a);
			else :
				_materialize_pending_ct(src);
		_gpu_write(dst);
		_gpu_quad(dst, original, limit, false, src, Color.WHITE, original, matrix, eff_mult, eff_off, smooth);
		dst.solid_region = Rect2i();
		return OK;

	# Fast path 1: CPU rectilinear normal blend without ColorTransform
	var cpu_started : int = _cpu_begin();
	if (rectilinear && (pixel_aligned || nearest_translation) && plain && raster.size.x * raster.size.y <= MAX_BITMAP_PIXELS) :
		if (nearest_translation) :
			# Match the affine path's pixel-center sampling for fractional translations.
			raster = _pixel_center_bounds(transformed);
			visible = raster.intersection(limit);
			if (!visible.has_area()) :
				_cpu_end(cpu_started);
				return OK;
		var dst_img : Image = sync_cpu(dst);
		var src_img : Image = sync_cpu(src);
		var scaled : Image = src_img;
		if (raster.size != src_img.get_size() || matrix.x.x < 0.0 || matrix.y.y < 0.0 || src_img == dst_img) :
			scaled = src_img.duplicate();
			if (raster.size != scaled.get_size()) :
				scaled.resize(raster.size.x, raster.size.y, Image.INTERPOLATE_BILINEAR if smooth else Image.INTERPOLATE_NEAREST);
			if (matrix.x.x < 0.0) :
				scaled.flip_x();
			if (matrix.y.y < 0.0) :
				scaled.flip_y();
		dst_img.blend_rect(scaled, Rect2i(visible.position - raster.position, visible.size), visible.position);
		dst.dirty_state = DirtyState.CPU_DIRTY;
		dst.solid_region = Rect2i();
		_cpu_end(cpu_started);
		return OK;

	# Fast path 2: Localized CPU software rasterizer (reads/writes ONLY the small visible sub-region,
	# avoiding 875 KB full-canvas get_data/set_data copies per draw call!)
	var dst_img : Image = sync_cpu(dst);
	var src_img : Image = sync_cpu(src);
	if (src_img == dst_img) :
		src_img = src_img.duplicate();
	var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
	var inverse : Transform2D = matrix.affine_inverse();
	var sw : int = src_img.get_width();
	var sh : int = src_img.get_height();
	var src_data : PackedByteArray = src_img.get_data();
	var sub_dst : Image = dst_img.get_region(visible);
	var dst_data : PackedByteArray = sub_dst.get_data();
	var vw : int = visible.size.x;
	var vh : int = visible.size.y;
	var vx0 : int = visible.position.x;
	var vy0 : int = visible.position.y;
	var ix_x : float = inverse.x.x;
	var ix_y : float = inverse.x.y;
	var iy_x : float = inverse.y.x;
	var iy_y : float = inverse.y.y;
	var io_x : float = inverse.origin.x;
	var io_y : float = inverse.origin.y;
	var rm : float = mult.r; var gm : float = mult.g; var bm : float = mult.b; var am : float = mult.a;
	var ro : float = offset.r; var go : float = offset.g; var bo : float = offset.b; var ao : float = offset.a;
	var is_normal : bool = blend == "normal" || blend == "layer";
	var dst_trans : bool = dst.transparent;

	for ly : int in range(vh) :
		var py : float = float(vy0 + ly) + 0.5;
		var base_sx : float = iy_x * py + io_x + ix_x * (float(vx0) + 0.5);
		var base_sy : float = iy_y * py + io_y + ix_y * (float(vx0) + 0.5);
		var row_dst : int = ly * vw * 4;
		for lx : int in range(vw) :
			var sample_x : int = floori(base_sx);
			var sample_y : int = floori(base_sy);
			base_sx += ix_x;
			base_sy += ix_y;
			if (sample_x < 0 || sample_y < 0 || sample_x >= sw || sample_y >= sh) :
				continue;
			var s_idx : int = (sample_y * sw + sample_x) * 4;
			var sa_byte : int = src_data[s_idx + 3];
			if (plain && sa_byte == 0) :
				continue;
			var d_idx : int = row_dst + lx * 4;
			if (plain && sa_byte == 255) :
				dst_data[d_idx] = src_data[s_idx];
				dst_data[d_idx + 1] = src_data[s_idx + 1];
				dst_data[d_idx + 2] = src_data[s_idx + 2];
				dst_data[d_idx + 3] = 255;
				continue;
			var fr : float = src_data[s_idx] * (1.0 / 255.0);
			var fg : float = src_data[s_idx + 1] * (1.0 / 255.0);
			var fb : float = src_data[s_idx + 2] * (1.0 / 255.0);
			var fa : float = sa_byte * (1.0 / 255.0);
			if (!plain) :
				fr = clampf(fr * rm + ro, 0.0, 1.0);
				fg = clampf(fg * gm + go, 0.0, 1.0);
				fb = clampf(fb * bm + bo, 0.0, 1.0);
				fa = clampf(fa * am + ao, 0.0, 1.0);
			if (fa <= 0.0 && is_normal) :
				continue;
			var br : float = dst_data[d_idx] * (1.0 / 255.0);
			var bg : float = dst_data[d_idx + 1] * (1.0 / 255.0);
			var bb : float = dst_data[d_idx + 2] * (1.0 / 255.0);
			var ba : float = (dst_data[d_idx + 3] * (1.0 / 255.0)) if dst_trans else 1.0;
			var rr : float; var rg : float; var rb : float; var ra : float;
			if (is_normal) :
				var inv_a : float = 1.0 - fa;
				ra = fa + ba * inv_a if dst_trans else 1.0;
				if (ra > 0.0001) :
					var k : float = ba * inv_a;
					rr = (fr * fa + br * k) / ra;
					rg = (fg * fa + bg * k) / ra;
					rb = (fb * fa + bb * k) / ra;
				else :
					rr = 0.0; rg = 0.0; rb = 0.0;
			else :
				var res : Color = _blend_pixel(Color(br, bg, bb, ba), Color(fr, fg, fb, fa), blend);
				rr = res.r; rg = res.g; rb = res.b; ra = res.a if dst_trans else 1.0;
			dst_data[d_idx] = roundi(rr * 255.0);
			dst_data[d_idx + 1] = roundi(rg * 255.0);
			dst_data[d_idx + 2] = roundi(rb * 255.0);
			dst_data[d_idx + 3] = roundi(ra * 255.0);

	sub_dst.set_data(vw, vh, false, Image.FORMAT_RGBA8, dst_data);
	dst_img.blit_rect(sub_dst, Rect2i(0, 0, vw, vh), visible.position);
	dst.dirty_state = DirtyState.CPU_DIRTY;
	dst.solid_region = Rect2i();
	if (_profile_enabled) :
		_profile.software_usec += Time.get_ticks_usec() - started;
		_profile.software_pixels += visible.get_area();
	_cpu_end(cpu_started);
	return OK;

func get_pixel(surface : Surface, x : int, y : int, include_alpha : bool) -> int :
	if (surface == null || surface.disposed || x < 0 || y < 0 || x >= surface.width || y >= surface.height) :
		return 0;
	var cpu_started : int = _cpu_begin();
	var img : Image = sync_cpu(surface);
	var c : Color = img.get_pixel(x, y);
	var rgba : int = c.to_rgba32();
	_cpu_end(cpu_started);
	if (include_alpha) :
		var a : int = (rgba & 255) if surface.transparent else 255;
		return (a << 24) | (rgba >> 8);
	return rgba >> 8;

func set_pixel(surface : Surface, x : int, y : int, argb : int, include_alpha : bool) -> void :
	if (surface == null || surface.disposed || x < 0 || y < 0 || x >= surface.width || y >= surface.height) :
		return;
	var cpu_started : int = _cpu_begin();
	var img : Image = sync_cpu(surface);
	var color : Color = _pixel_color(argb, surface.transparent);
	if (!include_alpha) :
		color.a = img.get_pixel(x, y).a if surface.transparent else 1.0;
	img.set_pixel(x, y, color);
	surface.dirty_state = DirtyState.CPU_DIRTY;
	surface.solid_region = Rect2i();
	_cpu_end(cpu_started);

func get_texture(surface : Surface) -> Texture2D :
	if (surface == null || surface.disposed) :
		return null;
	if (surface.has_pending_ct) :
		_materialize_pending_ct(surface);
	if (surface.dirty_state == DirtyState.GPU_DIRTY && is_instance_valid(surface.gpu_viewport)) :
		return surface.gpu_viewport.get_texture();
	var cpu_started : int = _cpu_begin();
	var texture : Texture2D = _cpu_texture(surface, false);
	_cpu_end(cpu_started);
	return texture;

func _cpu_texture(surface : Surface, for_sampling : bool) -> Texture2D :
	if (surface.cpu_image == null) :
		return null;
	if (surface.locked && for_sampling) :
		return ImageTexture.create_from_image(surface.cpu_image);
	if (surface.cpu_texture == null) :
		surface.cpu_texture = ImageTexture.create_from_image(surface.cpu_image);
		if (!surface.locked) :
			surface.dirty_state = DirtyState.CLEAN;
	elif (surface.dirty_state == DirtyState.CPU_DIRTY && !surface.locked) :
		if (_sampled_textures.has(surface.cpu_texture.get_instance_id())) :
			surface.cpu_texture = ImageTexture.create_from_image(surface.cpu_image);
		else :
			surface.cpu_texture.update(surface.cpu_image);
		surface.dirty_state = DirtyState.CLEAN;
	return surface.cpu_texture;

func _gpu_write(surface : Surface, replaces_all : bool = false) -> void :
	if (!replaces_all && surface.dirty_state == DirtyState.GPU_DIRTY && !_pending.is_empty() &&
			_pending[_pending.size() - 1] == surface && !_sampled_surfaces.has(surface.get_instance_id())) :
		return;
	if (_sampled_surfaces.has(surface.get_instance_id())) :
		# A queued command already captured this version as a source.
		_flush_gpu();
	if (!is_instance_valid(surface.gpu_viewport)) :
		var viewport := SubViewport.new();
		viewport.world_2d = World2D.new();
		viewport.disable_3d = true;
		viewport.transparent_bg = true;
		viewport.gui_disable_input = true;
		viewport.handle_input_locally = false;
		viewport.size = Vector2i(surface.width, surface.height);
		viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER;
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED;
		_host.add_child(viewport, false, Node.INTERNAL_MODE_BACK);
		surface.gpu_viewport = viewport;
		surface.gpu_canvas = viewport.world_2d.canvas;
	if (!_render_parent.is_valid()) :
		_render_parent = _host.get_viewport().get_viewport_rid();
	if (_pending.is_empty() && !RenderingServer.frame_post_draw.is_connected(_finish_gpu_frame)) :
		RenderingServer.frame_pre_draw.connect(_link_pending);
		RenderingServer.frame_post_draw.connect(_finish_gpu_frame);
	_pending.erase(surface);
	_pending.append(surface);
	surface.gpu_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE;
	if (replaces_all) :
		_clear_gpu_commands(surface);
	elif (surface.dirty_state != DirtyState.GPU_DIRTY) :
		var bounds := Rect2i(0, 0, surface.width, surface.height);
		# Seed the target before subsequent source-over operations.
		if (surface.solid_region.encloses(bounds)) :
			_gpu_quad(surface, Rect2(bounds), bounds, true, null, surface.solid_color);
		else :
			_gpu_quad(surface, Rect2(bounds), bounds, true, surface, Color.WHITE, Rect2(bounds));
	surface.dirty_state = DirtyState.GPU_DIRTY;

func _get_white_texture() -> ImageTexture :
	if (_white_texture == null) :
		var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8);
		img.set_pixel(0, 0, Color.WHITE);
		_white_texture = ImageTexture.create_from_image(img);
	return _white_texture;

func _get_draw_shader(overwrite : bool) -> Shader :
	if (overwrite) :
		if (_overwrite_shader == null) :
			_overwrite_shader = Shader.new();
			_overwrite_shader.code = DrawShader.code.replace("blend_premul_alpha", "blend_disabled");
		return _overwrite_shader;
	return DrawShader;

func _get_shared_material(mat_key : int, overwrite : bool, force_opaque : bool,
		source_opaque : bool, source_premultiplied : bool) -> ShaderMaterial :
	if (_shared_materials.has(mat_key)) :
		return _shared_materials[mat_key];
	var mat := ShaderMaterial.new();
	mat.shader = _get_draw_shader(overwrite);
	mat.set_shader_parameter(&"multiplier", Vector4(1.0, 1.0, 1.0, 1.0));
	mat.set_shader_parameter(&"offset", Vector4(0.0, 0.0, 0.0, 0.0));
	mat.set_shader_parameter(&"use_clip", false);
	mat.set_shader_parameter(&"solid", false);
	mat.set_shader_parameter(&"force_opaque", force_opaque);
	mat.set_shader_parameter(&"source_opaque", source_opaque);
	mat.set_shader_parameter(&"source_premultiplied", source_premultiplied);
	_shared_materials[mat_key] = mat;
	return mat;

func _resolve_gpu_source(dst : Surface, src : Surface, source_rect : Rect2, gpu_source : bool) -> Array :
	var texture : Texture2D;
	var out_rect : Rect2 = source_rect;
	if (gpu_source) :
		_sampled_surfaces[src.get_instance_id()] = src;
		texture = src.gpu_viewport.get_texture();
	elif (src.dirty_state == DirtyState.CPU_DIRTY && src.cpu_texture != null &&
			_sampled_textures.has(src.cpu_texture.get_instance_id()) &&
			source_rect.get_area() * 2 < src.width * src.height) :
		# Mutable staging bitmaps can be sampled several times per frame. Upload
		# the affected region when the cached texture belongs to an earlier draw.
		texture = ImageTexture.create_from_image(src.cpu_image.get_region(Rect2i(source_rect)));
		out_rect.position = Vector2.ZERO;
	else :
		texture = _cpu_texture(src, true);
		_sampled_textures[texture.get_instance_id()] = true;
	dst.gpu_sources.append(texture);
	return [texture, out_rect];

func _gpu_quad(dst : Surface, rect : Rect2, clip : Rect2i, overwrite : bool, src : Surface = null,
		solid : Color = Color.WHITE, source_rect : Rect2 = Rect2(), matrix : Transform2D = Transform2D.IDENTITY,
		mult : Color = Color.WHITE, offset : Color = Color(0, 0, 0, 0), smooth : bool = false) -> void :
	var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
	var gpu_source : bool = src != null && src.dirty_state == DirtyState.GPU_DIRTY;
	var no_offset : bool = offset == Color(0.0, 0.0, 0.0, 0.0);
	var unit_mult : bool = (mult.r >= 0.0 && mult.r <= 1.0 && mult.g >= 0.0 && mult.g <= 1.0 &&
			mult.b >= 0.0 && mult.b <= 1.0 && mult.a >= 0.0 && mult.a <= 1.0);
	var is_id : bool = matrix == Transform2D.IDENTITY;
	var bounds_rect : Rect2 = rect if is_id else (matrix * rect).abs();
	if (no_offset && unit_mult && Rect2(clip).encloses(bounds_rect)) :
		var force_opaque : bool = overwrite && !dst.transparent;
		var source_opaque : bool = src != null && !src.transparent;
		var source_premul : bool = gpu_source && src.transparent;
		var no_material : bool = !dst.transparent && src != null && !gpu_source && (!overwrite || !src.transparent);
		var mat_key : int = -1 if no_material else (
			int(overwrite) | (int(force_opaque) << 1) | (int(source_opaque) << 2) | (int(source_premul) << 3));
		var tex : Texture2D;
		var tex_src_rect : Rect2;
		var quad_modulate : Color;
		if (src == null) :
			tex = _get_white_texture();
			tex_src_rect = Rect2(0.0, 0.0, 1.0, 1.0);
			quad_modulate = solid * mult;
		else :
			var resolved : Array = _resolve_gpu_source(dst, src, source_rect, gpu_source);
			tex = resolved[0];
			tex_src_rect = resolved[1];
			quad_modulate = mult;
		if (!dst.gpu_batch_item.is_valid() || dst.gpu_batch_smooth != smooth || dst.gpu_batch_mat_key != mat_key) :
			var b_item : RID = _gpu_next_item(dst);
			var mat_rid : RID = RID() if mat_key < 0 else _get_shared_material(
				mat_key, overwrite, force_opaque, source_opaque, source_premul).get_rid();
			RenderingServer.canvas_item_set_material(b_item, mat_rid);
			RenderingServer.canvas_item_set_transform(b_item, Transform2D.IDENTITY);
			var b_filter : int = RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_LINEAR if smooth else RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_NEAREST;
			RenderingServer.canvas_item_set_default_texture_filter(b_item, b_filter);
			dst.gpu_batch_item = b_item;
			dst.gpu_batch_smooth = smooth;
			dst.gpu_batch_xform = false;
			dst.gpu_batch_mat_key = mat_key;
		if (!is_id) :
			RenderingServer.canvas_item_add_set_transform(dst.gpu_batch_item, matrix);
			dst.gpu_batch_xform = true;
		elif (dst.gpu_batch_xform) :
			RenderingServer.canvas_item_add_set_transform(dst.gpu_batch_item, Transform2D.IDENTITY);
			dst.gpu_batch_xform = false;
		RenderingServer.canvas_item_add_texture_rect_region(dst.gpu_batch_item, rect, tex.get_rid(), tex_src_rect, quad_modulate);
		_profile_quad(started);
		return;
	dst.gpu_batch_item = RID();
	dst.gpu_batch_xform = false;
	dst.gpu_batch_mat_key = -2;
	var item : RID = _gpu_next_item(dst);
	var material : ShaderMaterial = _gpu_item_material(dst, dst.gpu_item_cursor - 1);
	material.shader = _get_draw_shader(overwrite);
	material.set_shader_parameter(&"multiplier", Vector4(mult.r, mult.g, mult.b, mult.a));
	material.set_shader_parameter(&"offset", Vector4(offset.r, offset.g, offset.b, offset.a));
	material.set_shader_parameter(&"clip_rect", Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y));
	material.set_shader_parameter(&"use_clip", true);
	material.set_shader_parameter(&"solid", src == null);
	material.set_shader_parameter(&"solid_color", Vector4(solid.r, solid.g, solid.b, solid.a));
	material.set_shader_parameter(&"force_opaque", overwrite && !dst.transparent);
	material.set_shader_parameter(&"source_opaque", src != null && !src.transparent);
	material.set_shader_parameter(&"source_premultiplied", gpu_source && src.transparent);
	RenderingServer.canvas_item_set_material(item, material.get_rid());
	RenderingServer.canvas_item_set_transform(item, matrix);
	if (src == null) :
		RenderingServer.canvas_item_add_rect(item, rect, Color.WHITE);
		_profile_quad(started);
		return;
	var resolved_fb : Array = _resolve_gpu_source(dst, src, source_rect, gpu_source);
	var texture : Texture2D = resolved_fb[0];
	source_rect = resolved_fb[1];
	var filter : int = RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_LINEAR if smooth else RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_NEAREST;
	RenderingServer.canvas_item_set_default_texture_filter(item, filter);
	RenderingServer.canvas_item_add_texture_rect_region(item, rect, texture.get_rid(), source_rect);

	_profile_quad(started);

func _gpu_quad_tex(dst : Surface, rect : Rect2, clip : Rect2i, overwrite : bool, texture : Texture2D,
		source_opaque : bool, source_premultiplied : bool, source_rect : Rect2,
		mult : Color, offset : Color) -> void :
	var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
	dst.gpu_batch_item = RID();
	dst.gpu_batch_xform = false;
	dst.gpu_batch_mat_key = -2;
	var item : RID = _gpu_next_item(dst);
	var material : ShaderMaterial = _gpu_item_material(dst, dst.gpu_item_cursor - 1);
	material.shader = _get_draw_shader(overwrite);
	material.set_shader_parameter(&"multiplier", Vector4(mult.r, mult.g, mult.b, mult.a));
	material.set_shader_parameter(&"offset", Vector4(offset.r, offset.g, offset.b, offset.a));
	material.set_shader_parameter(&"clip_rect", Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y));
	material.set_shader_parameter(&"use_clip", true);
	material.set_shader_parameter(&"solid", false);
	material.set_shader_parameter(&"solid_color", Vector4(1.0, 1.0, 1.0, 1.0));
	material.set_shader_parameter(&"force_opaque", overwrite && !dst.transparent);
	material.set_shader_parameter(&"source_opaque", source_opaque);
	material.set_shader_parameter(&"source_premultiplied", source_premultiplied);
	RenderingServer.canvas_item_set_material(item, material.get_rid());
	RenderingServer.canvas_item_set_transform(item, Transform2D.IDENTITY);
	dst.gpu_sources.append(texture);
	RenderingServer.canvas_item_set_default_texture_filter(item, RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_NEAREST);
	RenderingServer.canvas_item_add_texture_rect_region(item, rect, texture.get_rid(), source_rect);
	_profile_quad(started);

func _profile_quad(started : int) -> void :
	if (_profile_enabled) :
		_profile.submit_usec += Time.get_ticks_usec() - started;
		_profile.quads += 1;

func _link_pending() -> void :
	var parent : RID = _render_parent;
	for index : int in range(_pending.size() - 1, -1, -1) :
		if (!is_instance_valid(_pending[index].gpu_viewport) || !_pending[index].gpu_viewport.is_inside_tree()) :
			continue;
		var viewport : RID = _pending[index].gpu_viewport.get_viewport_rid();
		RenderingServer.viewport_set_parent_viewport(viewport, parent);
		parent = viewport;

func _flush_gpu() -> void :
	_link_pending();
	var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
	RenderingServer.force_draw(false);
	_finish_gpu_frame();
	if (_profile_enabled) :
		_profile.forced_draw_usec += Time.get_ticks_usec() - started;
		_profile.forced_draws += 1;

func _finish_gpu_frame() -> void :
	if (RenderingServer.frame_pre_draw.is_connected(_link_pending)) :
		RenderingServer.frame_pre_draw.disconnect(_link_pending);
		RenderingServer.frame_post_draw.disconnect(_finish_gpu_frame);
	for surface : Surface in _pending :
		_clear_gpu_commands(surface);
		if (is_instance_valid(surface.gpu_viewport)) :
			surface.gpu_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED;
			RenderingServer.viewport_set_parent_viewport(surface.gpu_viewport.get_viewport_rid(), RID());
	_pending.clear();
	_sampled_surfaces.clear();
	_sampled_textures.clear();
	for surface : Surface in _retired :
		_free_surface(surface);
	_retired.clear();

func _clear_gpu_commands(surface : Surface) -> void :
	for index : int in range(surface.gpu_item_cursor) :
		RenderingServer.canvas_item_clear(surface.gpu_items[index]);
	surface.gpu_sources.clear();
	surface.gpu_item_cursor = 0;
	surface.gpu_batch_item = RID();
	surface.gpu_batch_xform = false;
	surface.gpu_batch_mat_key = -2;

func _gpu_next_item(surface : Surface) -> RID :
	if (surface.gpu_item_cursor == surface.gpu_items.size()) :
		var item : RID = RenderingServer.canvas_item_create();
		RenderingServer.canvas_item_set_parent(item, surface.gpu_canvas);
		surface.gpu_items.append(item);
	var out : RID = surface.gpu_items[surface.gpu_item_cursor];
	surface.gpu_item_cursor += 1;
	RenderingServer.canvas_item_set_draw_index(out, surface.gpu_item_cursor);
	return out;

func _gpu_item_material(surface : Surface, item_index : int) -> ShaderMaterial :
	while (surface.gpu_materials.size() <= item_index) :
		surface.gpu_materials.append(ShaderMaterial.new());
	return surface.gpu_materials[item_index];

static func _unpremultiply(image : Image) -> void :
	var bytes : PackedByteArray = image.get_data();
	for index : int in range(0, bytes.size(), 4) :
		var alpha : int = bytes[index + 3];
		if (alpha > 0 && alpha < 255) :
			var scale : float = 255.0 / float(alpha);
			bytes[index] = mini(255, roundi(bytes[index] * scale));
			bytes[index + 1] = mini(255, roundi(bytes[index + 1] * scale));
			bytes[index + 2] = mini(255, roundi(bytes[index + 2] * scale));
	image.set_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, bytes);

static func _pixel_color(argb : int, transparent : bool) -> Color :
	var u : int = argb & 0xffffffff;
	return Color.hex(((u << 8) & 0xffffffff) | ((u >> 24) & 255 if transparent else 255));

static func _pixel_center_bounds(rect : Rect2) -> Rect2i :
	var half := Vector2(0.5, 0.5);
	var start := Vector2i((rect.position - half).ceil());
	return Rect2i(start, Vector2i((rect.end - half).ceil()) - start);

static func _blend_pixel(back : Color, front : Color, mode : String) -> Color :
	if (mode == "alpha" || mode == "erase") :
		back.a *= front.a if mode == "alpha" else 1.0 - front.a;
		return back;
	var a := Vector3(back.r, back.g, back.b);
	var b := Vector3(front.r, front.g, front.b);
	match mode :
		"add": b = (a + b).clamp(Vector3.ZERO, Vector3.ONE);
		"subtract": b = (a - b).clamp(Vector3.ZERO, Vector3.ONE);
		"multiply": b = a * b;
		"screen": b = Vector3.ONE - (Vector3.ONE - a) * (Vector3.ONE - b);
	return back.blend(Color(b.x, b.y, b.z, front.a));
