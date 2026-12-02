@tool
@icon("../icons/swf_sprite_2d.svg")
class_name SwfSprite2D extends Sprite2D;

signal swf_frame_changed(frame : int);
signal animation_finished;

const Timeline = preload("../swf_phaser/SwfTimeline.gd");
const Assets = preload("SwfAssets.gd");
const SwfCompositor = preload("SWFCompositor.gd");
const AudioPlayback = preload("SwfAudioPlayback.gd");
const SpriteTexture = preload("SwfSpriteTexture.gd");
const ZERO_COLOR : Color = Color(0, 0, 0, 0);
const MAX_NESTING : int = 64;

@export var swf_film : SwfFilm :
	set(value) :
		if (swf_film == value) :
			return;
		if (swf_film != null && swf_film.changed.is_connected(_film_changed)) :
			swf_film.changed.disconnect(_film_changed);
		swf_film = value;
		if (swf_film != null) :
			swf_film.changed.connect(_film_changed);
		_film_changed();

@export var character_id : int = 0 :
	set(value) :
		character_id = value;
		_rebind();

@export var playing : bool = false :
	set(value) :
		if (playing == value) :
			return;
		playing = value;
		if (playing && play_once) :
			var clip : Animation = _clip();
			if (clip != null) :
				if (speed > 0.0 && _time >= clip.length) :
					seek(0.0);
				elif (speed < 0.0 && _time <= 0.0) :
					seek(clip.length);
		if (_audio != null) :
			_audio.pause(! playing);
		_sync_processing();

## 在原始 SWF 帧之间平滑变换、颜色和形变
@export var interpolate_frames : bool = false :
	set(value) :
		interpolate_frames = value;
		_samples.clear();
		_invalidate();

@export var play_once : bool = false;
@export var speed : float = 1.0;
@export var audio_bus : StringName = &"Master";
@export var audio_enabled : bool = true :
	set(value) :
		audio_enabled = value;
		if (! value) :
			_clear_audio();
		_sync_processing();

## 帧号从 1 开始
@export var current_frame : int = 1 :
	get :
		return _authored_frame if _saving_scene else _frame_number();
	set(value) :
		_authored_frame = maxi(value, 1);
		seek(float(_authored_frame - 1) / _rate());

@export var clip_to_stage : bool = false :
	set(value) :
		clip_to_stage = value;
		_invalidate();

@export var draw_stage_background : bool = false :
	set(value) :
		draw_stage_background = value;
		_invalidate();

## 离屏效果采样倍率
@export_range(0.5, 4.0, 0.5) var effect_resolution : float = 1.0 :
	set(value) :
		effect_resolution = clampf(value, 0.5, 4.0);
		_invalidate();

## 从时间轴起点计时，单位为秒
var timeline_time : float :
	get :
		return _time;
	set(value) :
		if (! is_finite(value)) :
			return;
		_set_time(maxf(value, 0.0), true);

var _time : float = 0.0;
var _tick : int = -1;
var _dirty : bool = false;
var _assets : Assets;
var _uses_device_strokes : bool = false;
var _compositor : SwfCompositor;
var _layouts : Dictionary = {};
var _samples : Dictionary = {};
var _audio : AudioPlayback;
var _audio_tick : int = -1;
var _screen_matrix : Transform2D = Transform2D.IDENTITY;
var _observed_library : AnimationLibrary;
var _sprite_texture : SpriteTexture;
var _fallback_texture : Texture2D;
var _source_rect : Rect2 = Rect2();
var _destination_rect : Rect2 = Rect2();
var _clip_uv : bool = false;
var _authored_frame : int = 1;
var _saving_scene : bool = false;

func _enter_tree() -> void :
	if (Engine.is_editor_hint()) :
		add_to_group(&"swf_editor_preview");
	_sync_texture();
	_sync_processing();
	_invalidate();

func _exit_tree() -> void :
	_clear_audio();
	_release_renderer();
	_dirty = false;

func _process(delta : float) -> void :
	if (playing) :
		advance(delta);
	if (! _dirty && _compositor != null && is_visible_in_tree()) :
		var viewport_matrix : Transform2D = _viewport_matrix();
		var region : Rect2 = _visible_region(viewport_matrix * _compositor.root.transform);
		if (_compositor.is_outside(region) != _compositor.drawing_suppressed || (_compositor.pass_cursor > 0
				&& _compositor.update_pixel_scale(_offscreen_pixel_scale(viewport_matrix)))) :
			_invalidate();
	if (_audio != null) :
		_audio.update(absf(speed));
		if (_audio.voices.is_empty()) :
			_audio = null;
			_sync_processing();

func _notification(what : int) -> void :
	if (what == NOTIFICATION_EDITOR_PRE_SAVE) :
		_saving_scene = true;
	elif (what == NOTIFICATION_EDITOR_POST_SAVE) :
		_saving_scene = false;
	elif (what == NOTIFICATION_VISIBILITY_CHANGED && is_visible_in_tree()) :
		_invalidate();
	elif (what == NOTIFICATION_TRANSFORM_CHANGED) :
		_invalidate();

func _rate() -> float :
	return swf_film.frame_rate if swf_film != null else 12.0;

func _clip() -> Animation :
	return _get_clip(character_id);

func _get_clip(id : int) -> Animation :
	var library : AnimationLibrary = get_animation_library();
	if (library == null) :
		return null;
	var clip_name : StringName = &"main" if id == 0 else StringName("sprite_%d" % id);
	return library.get_animation(clip_name) if library.has_animation(clip_name) else null;

func _frame_count(clip : Animation) -> int :
	return maxi(1, roundi(clip.length * _rate())) if clip != null else 1;

func _frame_number() -> int :
	var clip : Animation = _clip();
	if (clip == null) :
		return floori(_time * _rate() + 0.000001) + 1;
	var count : int = _frame_count(clip);
	var tick : int = floori(_time * _rate() + 0.000001);
	return (mini(tick, count - 1) if play_once else posmod(tick, count)) + 1;

func get_animation_library() -> AnimationLibrary :
	if (swf_film == null) :
		return null;
	# 工具脚本未激活时仍可读取导入字段
	return swf_film.get(&"animation_library") as AnimationLibrary;

## 返回当前时间轴中按深度排序的轨道，包括当前帧没有对象的轨道
func get_track_depths(parent_depth_path : PackedInt32Array = PackedInt32Array()) -> PackedInt32Array :
	var timeline : Dictionary = _resolve_track_timeline(parent_depth_path);
	if (timeline.is_empty()) :
		return PackedInt32Array();
	var depths : PackedInt32Array = PackedInt32Array(_layout(timeline.clip).keys());
	depths.sort();
	return depths;

## 返回 SWF 深度及其 Godot Animation 属性轨道索引。不存在时返回空字典
func get_track(depth : int, parent_depth_path : PackedInt32Array = PackedInt32Array()) -> Dictionary :
	var timeline : Dictionary = _resolve_track_timeline(parent_depth_path);
	if (timeline.is_empty()) :
		return {};
	var tracks : Dictionary = _layout(timeline.clip).get(depth, {});
	if (tracks.is_empty()) :
		return {};
	return {"depth": depth, "animation": timeline.clip, "tracks": tracks.duplicate()};

## 返回当前帧上对象的放置状态及注册点坐标。空轨道返回空字典
func get_track_object(depth : int, parent_depth_path : PackedInt32Array = PackedInt32Array()) -> Dictionary :
	var timeline : Dictionary = _resolve_track_timeline(parent_depth_path);
	if (timeline.is_empty()) :
		return {};
	var states : Dictionary = _sample_display_list(timeline.clip, timeline.frame);
	var placement : Dictionary = states.get(depth, {});
	if (int(placement.get("character", 0)) == 0) :
		return {};
	var result : Dictionary = placement.duplicate();
	var transform : Transform2D = _current_display_transform() * timeline.matrix * placement.matrix;
	result.transform = transform;
	result.position = transform.origin;
	result.global_position = to_global(transform.origin);
	return result;

## 返回对象注册点的 Vector2。当前帧没有该对象时返回 null
func get_track_object_position(depth : int, use_global_position : bool = false,
		parent_depth_path : PackedInt32Array = PackedInt32Array()) -> Variant :
	var object : Dictionary = get_track_object(depth, parent_depth_path);
	return object.get("global_position" if use_global_position else "position");

func _resolve_track_timeline(parent_depth_path : PackedInt32Array) -> Dictionary :
	var clip : Animation = _clip();
	if (clip == null || parent_depth_path.size() >= MAX_NESTING) :
		return {};
	var tick : int = floori(_time * _rate() + 0.000001);
	var frame : int = current_frame - 1;
	var matrix : Transform2D = Transform2D.IDENTITY;
	for index : int in range(parent_depth_path.size()) :
		var states : Dictionary = _sample_display_list(clip, frame);
		var placement : Dictionary = states.get(parent_depth_path[index], {});
		var id : int = placement.get("character", 0);
		if (id <= 0) :
			return {};
		clip = _get_clip(id);
		if (clip == null) :
			return {};
		matrix *= placement.matrix;
		tick = _child_tick(placement, frame, tick);
		frame = posmod(tick, _frame_count(clip));
	return {"clip": clip, "frame": frame, "matrix": matrix};

func play() -> void :
	playing = true;

func pause() -> void :
	playing = false;

func stop() -> void :
	pause();
	seek(0.0);

func restart() -> void :
	seek(0.0);
	play();

func seek(seconds : float) -> void :
	timeline_time = seconds;
	_clear_audio();

func next_step() -> void :
	advance(1.0 / _rate(), true);

## 暂停时也可逐帧推进
func advance(delta : float, ignore_speed : bool = false) -> void :
	var clip : Animation = _clip();
	if (clip == null || ! is_finite(delta)) :
		return;
	var target : float = _time + delta * (1.0 if ignore_speed else speed);
	if (playing && ! ignore_speed && target >= _time && speed > 0.0) :
		_advance_audio(target);
	if (play_once && ((target >= clip.length && target > _time) || (target < 0.0 && target < _time))) :
		timeline_time = clampf(target, 0.0, clip.length);
		if (playing) :
			pause();
			animation_finished.emit();
	elif (target < 0.0) :
		timeline_time = fposmod(target, clip.length);
	else :
		_set_time(target, false);

func set_symbol(symbol_name : String) -> bool :
	if (swf_film == null || ! swf_film.symbols.has(symbol_name)) :
		return false;
	character_id = swf_film.symbols[symbol_name];
	return true;

func _set_time(value : float, force : bool) -> void :
	var previous : int = current_frame;
	var time_changed : bool = _time != value;
	_time = value;
	var tick : int = floori(_time * _rate() + 0.000001);
	if (force || _tick != tick || (interpolate_frames && time_changed)) :
		_tick = tick;
		_samples.clear();
		_invalidate();
		if (previous != current_frame) :
			swf_frame_changed.emit(current_frame);

func _sync_processing() -> void :
	set_process(swf_film != null || _audio != null);

func _film_changed() -> void :
	if (_assets != null && _assets.film == swf_film) :
		_assets.clear_caches();
	var library : AnimationLibrary = get_animation_library();
	if (library != _observed_library) :
		if (_observed_library != null) :
			_observed_library.animation_changed.disconnect(_clip_changed);
			_observed_library.changed.disconnect(_library_changed);
		_observed_library = library;
		if (library != null) :
			library.animation_changed.connect(_clip_changed);
			library.changed.connect(_library_changed);
	_rebind();

func _clip_changed(_name : StringName) -> void :
	_library_changed();

func _library_changed() -> void :
	if (_assets != null) :
		_assets.clear_caches();
	_layouts.clear();
	_samples.clear();
	notify_property_list_changed();
	_invalidate();

func _rebind() -> void :
	_clear_audio();
	_release_renderer();
	_layouts.clear();
	_samples.clear();
	var uses_device_strokes : bool = false;
	if (swf_film != null) :
		for shape : Dictionary in swf_film.shapes.values() :
			if (shape.get("device_strokes", false)) :
				uses_device_strokes = true;
				break;
	set_notify_transform(uses_device_strokes);
	_uses_device_strokes = uses_device_strokes;
	_sync_texture();
	notify_property_list_changed();
	_sync_processing();
	_invalidate();

func _sync_texture() -> void :
	if (swf_film == null) :
		if (_sprite_texture != null) :
			texture = _fallback_texture;
			_sprite_texture = null;
			_fallback_texture = null;
			_source_rect = Rect2();
			_destination_rect = Rect2();
		return;
	if (_sprite_texture == null) :
		_fallback_texture = texture;
		_sprite_texture = SpriteTexture.new();
		_sprite_texture.layout_changed.connect(_update_sprite_layout);
	var stage : Rect2 = swf_film.get(&"stage_rect");
	_sprite_texture.size = stage.size.ceil().max(Vector2.ONE);
	texture = _sprite_texture;
	queue_redraw();

func _update_sprite_layout(destination : Rect2, source : Rect2, clip_uv : bool) -> void :
	if (_destination_rect == destination && _source_rect == source && _clip_uv == clip_uv) :
		return;
	_destination_rect = destination;
	_source_rect = source;
	_clip_uv = clip_uv;
	_invalidate();

func _validate_property(property : Dictionary) -> void :
	if (property.name == &"texture" && swf_film != null) :
		property.usage = PROPERTY_USAGE_NONE;

func _release_renderer() -> void :
	if (_compositor != null) :
		_compositor.release();
	_compositor = null;
	_assets = null;

func _clear_audio() -> void :
	if (_audio != null) :
		_audio.clear();
		_audio = null;
	_audio_tick = floori(_time * _rate() + 0.000001) - 1;
	_sync_processing();

func _advance_audio(target : float) -> void :
	if (! audio_enabled || Engine.is_editor_hint() || swf_film.sounds.is_empty()) :
		return;
	var through : int = floori(target * _rate() + 0.000001);
	var clip : Animation = _clip();
	if (play_once) :
		through = mini(through, _frame_count(clip) - 1);
	for tick in range(maxi(_audio_tick + 1, through - 240), through + 1) :
		var active : Dictionary = {};
		_visit_sounds(clip, tick, "", active, 0);
		if (_audio != null) :
			_audio.prune_streams(active);
	_audio_tick = through;

func _visit_sounds(clip : Animation, tick : int, path : String, active : Dictionary, nesting : int) -> void :
	if (nesting >= MAX_NESTING) :
		return;
	var frame : int = posmod(tick, _frame_count(clip));
	var track : int = clip.get_meta(&"swf_sound_track", -1);
	if (track >= 0 && track < clip.get_track_count() && clip.track_get_type(track) == Animation.TYPE_METHOD) :
		active[path] = true;
		var key : int = clip.track_find_key(track, frame / _rate(), Animation.FIND_MODE_APPROX);
		if (key >= 0 && clip.method_track_get_name(track, key) == &"_play_swf_sounds") :
			_play_swf_sounds(clip.method_track_get_params(track, key)[0], path);
	var states : Dictionary = (_assets.sample(clip, _layout(clip), frame, _rate()) if _assets != null && !interpolate_frames
		else Timeline.sample(clip, _layout(clip), frame / _rate()));
	for depth : int in states :
		var placement : Dictionary = states[depth];
		var nested : Animation = _get_clip(placement.character);
		if (nested != null) :
			var child_tick : int = _child_tick(placement, frame, tick);
			_visit_sounds(nested, child_tick, "%s/%d:%d" % [path, depth, placement.character], active, nesting + 1);

func _play_swf_sounds(events : Array, path : String = "") -> void :
	if (! audio_enabled || Engine.is_editor_hint() || swf_film == null || ! is_inside_tree()) :
		return;
	if (_audio == null) :
		_audio = AudioPlayback.new(self);
		_sync_processing();
	for event : Dictionary in events :
		var id : int = event.id if event.id is int else swf_film.symbols.get(event.id, 0);
		_audio.event(id, swf_film.sounds.get(id, {}), event, path, speed, audio_bus);

func _invalidate() -> void :
	if (is_inside_tree() && ! _dirty) :
		_dirty = true;
		_rebuild.call_deferred();

func _rebuild() -> void :
	_dirty = false;
	if (! is_inside_tree() || ! is_visible_in_tree() || swf_film == null) :
		return;
	if (_compositor == null) :
		_assets = Assets.acquire(swf_film);
		_compositor = SwfCompositor.new(self, _assets);
	var viewport_matrix : Transform2D = _viewport_matrix();
	_compositor.pixel_scale = _offscreen_pixel_scale(viewport_matrix);
	var stage : Rect2 = swf_film.stage_rect;
	var source_rect : Rect2 = Rect2(_source_rect.position + stage.position, _source_rect.size);
	var display_transform : Transform2D = _display_transform(source_rect, _destination_rect);
	_screen_matrix = get_global_transform_with_canvas() * display_transform;
	var region : Rect2 = _visible_region(viewport_matrix * display_transform);
	var background : Color = swf_film.background_color if draw_stage_background else ZERO_COLOR;
	var uses_sprite_region : bool = region_enabled || hframes > 1 || vframes > 1;
	var should_crop : bool = uses_sprite_region || clip_to_stage;
	var crop : Rect2 = Rect2();
	if (should_crop) :
		crop = stage.intersection(source_rect) if uses_sprite_region else stage;
		var crop_bounds : Rect2 = SwfCompositor.crop_target_bounds(stage, crop, clip_to_stage, _clip_uv);
		# 固定输出边界可在采样时间轴前判断
		if (_compositor.suppress_if_outside(crop_bounds, display_transform, region)) :
			return;
	_samples.clear();
	var entries : Array;
	var clip : Animation = _clip();
	var tick : int = floori(_time * _rate() + 0.000001);
	# Collection is independent of player placement except device-space strokes.
	# Absolute tick preserves continuous nested clip timing; fractions preserve interpolation.
	var entry_key : Array = [character_id, current_frame, tick, _time if interpolate_frames else 0.0,
		_screen_matrix if _uses_device_strokes else Transform2D.IDENTITY];
	var cached : Variant = _assets.cached_entries(entry_key);
	if (cached is Array) :
		entries = cached;
	elif (clip != null) :
		var frame : int = current_frame - 1;
		entries = _collect_timeline(clip, frame, tick, Transform2D.IDENTITY, Color.WHITE, ZERO_COLOR, false, 0);
	else :
		var state : Dictionary = Timeline.DEFAULT.duplicate();
		state.character = character_id;
		entries = _collect_object(state, 0, Transform2D.IDENTITY, Color.WHITE, ZERO_COLOR, false, 0);
	if (!(cached is Array)) :
		_assets.cache_entries(entry_key, entries);
	_compositor.render(entries, stage, clip_to_stage, background, display_transform, should_crop, crop, _clip_uv, region);

func _viewport_matrix() -> Transform2D :
	return get_viewport().get_final_transform() * get_global_transform_with_canvas();

func _offscreen_pixel_scale(transform : Transform2D) -> Vector2 :
	var density : Vector2 = Vector2(transform.x.length(), transform.y.length());
	return density.min(Vector2.ONE) * effect_resolution;

func _visible_region(transform : Transform2D) -> Rect2 :
	var viewport : Viewport = get_viewport();
	var size : Vector2 = viewport.size if viewport is Window || viewport is SubViewport else viewport.get_visible_rect().size;
	if (size.x <= 0.0 || size.y <= 0.0 || absf(transform.determinant()) < 0.00000001) :
		return Rect2();
	return transform.affine_inverse() * Rect2(Vector2.ZERO, size).grow(2.0);

# 查询可在 Sprite2D 发出下一次绘制通知之前发生，所以使用当前属性
func _current_display_transform() -> Transform2D :
	var stage : Rect2 = swf_film.stage_rect;
	var base_rect : Rect2 = region_rect if region_enabled else Rect2(Vector2.ZERO, stage.size.ceil().max(Vector2.ONE));
	var frame_size : Vector2 = base_rect.size / Vector2(hframes, vframes);
	var source : Rect2 = Rect2(stage.position + base_rect.position + Vector2(frame_coords) * frame_size, frame_size);
	var destination : Vector2 = offset - frame_size * 0.5 if centered else offset;
	if (is_inside_tree() && get_viewport().snap_2d_transforms_to_pixel) :
		destination = (destination + Vector2(0.5, 0.5)).floor();
	var sign_x : float = -1.0 if flip_h else 1.0;
	var sign_y : float = -1.0 if flip_v else 1.0;
	return _display_transform(source, Rect2(destination, frame_size * Vector2(sign_x, sign_y)));

func _display_transform(source : Rect2, destination : Rect2) -> Transform2D :
	if (! source.has_area()) :
		return Transform2D.IDENTITY;
	var direction : Vector2 = destination.size.sign();
	var origin : Vector2 = destination.position + destination.size.abs() * (Vector2.ONE - direction) * 0.5;
	return Transform2D(Vector2(direction.x, 0), Vector2(0, direction.y), origin - direction * source.position);

func _child_tick(placement : Dictionary, frame : int, tick : int) -> int :
	return tick if placement.get("continuous", false) else maxi(0, frame - placement.birth_frame);

func _layout(clip : Animation) -> Dictionary :
	if (! _layouts.has(clip)) :
		_layouts[clip] = Timeline.get_layout(clip);
	return _layouts[clip];

func _sample_display_list(clip : Animation, frame : int) -> Dictionary :
	var key : Array = [clip, frame];
	if (_samples.has(key)) :
		return _samples[key];
	var states : Dictionary = Timeline.sample(clip, _layout(clip), frame / _rate());
	if (interpolate_frames) :
		var position_in_frames : float = _time * _rate();
		var fraction : float = position_in_frames - floorf(position_in_frames + 0.000001);
		if (fraction > 0.000001 && frame + 1 < _frame_count(clip)) :
			_interpolate_display_list(clip, frame, states, fraction);
	_samples[key] = states;
	return states;

func _interpolate_display_list(clip : Animation, frame : int, states : Dictionary, weight : float) -> void :
	var rate : float = _rate();
	for marker : StringName in clip.get_marker_names() :
		if (roundi(clip.get_marker_time(marker) * rate) == frame + 1) :
			return;
	var next_states : Dictionary = Timeline.sample(clip, _layout(clip), (frame + 1) / rate);
	for depth : int in states :
		var current : Dictionary = states[depth];
		var next : Dictionary = next_states.get(depth, {});
		if (next.is_empty() || current.character != next.character || current.birth_frame != next.birth_frame) :
			continue;
		if (current.visible != next.visible || current.clip_depth != next.clip_depth) :
			continue;
		if (current.matrix != next.matrix) :
			var from : Transform2D = current.matrix;
			var to : Transform2D = next.matrix;
			if (from.determinant() * to.determinant() > 0.0) :
				current.matrix = from.interpolate_with(to, weight);
			else :
				from.origin = from.origin.lerp(to.origin, weight);
				current.matrix = from;
		current.multiply = current.multiply.lerp(next.multiply, weight);
		current.add = current.add.lerp(next.add, weight);
		current.ratio = roundi(lerpf(current.ratio, next.ratio, weight));

func _collect_timeline(clip : Animation, frame : int, tick : int, matrix : Transform2D,
		mult : Color, add : Color, mask_only : bool, nesting : int, inside_layer : bool = false) -> Array :
	var states : Dictionary = _sample_display_list(clip, frame);
	var output : Array = [];
	var masks : Array = [];
	var depths : Array = states.keys();
	depths.sort();
	for depth : int in depths :
		var placement : Dictionary = states[depth];
		if (placement.character == 0 || ! placement.visible) :
			continue;
		var is_mask : bool = placement.clip_depth > depth;
		if (! is_mask && ! mask_only && ! inside_layer && placement.blend in [11, 12]) :
			continue;
		var child_tick : int = _child_tick(placement, frame, tick);
		var objects : Array = _collect_object(placement, child_tick, matrix, mult, add, mask_only || is_mask, nesting, inside_layer);
		var active_masks : Array = [];
		for mask : Dictionary in masks :
			if (depth <= mask.end) :
				active_masks.append(mask.entry);
		if (is_mask) :
			masks.append({"end": placement.clip_depth, "entry": _group(objects)});
		elif (! objects.is_empty()) :
			_append_object(output, objects, active_masks, placement, mask_only);
	return output;

func _collect_object(placement : Dictionary, tick : int, matrix : Transform2D, mult : Color,
		add : Color, mask_only : bool, nesting : int, inside_layer : bool = false) -> Array :
	if (nesting >= MAX_NESTING) :
		return [];
	var id : int = placement.character;
	var local : Transform2D = matrix * placement.matrix;
	if (absf(local.determinant()) < 0.00000001) :
		return [];
	var combined_mult : Color = mult * placement.multiply;
	var combined_add : Color = add + mult * placement.add;
	var layer : bool = inside_layer || placement.blend == 2;
	var clip : Animation = _get_clip(id) if id > 0 else null;
	if (clip != null) :
		var frame : int = posmod(tick, _frame_count(clip));
		return _collect_timeline(clip, frame, tick, local, combined_mult, combined_add, mask_only, nesting + 1, layer);
	if (swf_film.static_symbols.has(id)) :
		var output : Array = [];
		for child : Dictionary in swf_film.static_symbols[id] :
			if (! layer && ! mask_only && child.blend in [11, 12]) :
				continue;
			var objects : Array = _collect_object(child, tick, local, combined_mult, combined_add, mask_only, nesting + 1, layer);
			if (! objects.is_empty()) :
				_append_object(output, objects, [], child, mask_only);
		return output;
	var primitives : Array = _assets.primitives(id, placement.ratio, _screen_matrix * local);
	if (primitives.is_empty()) :
		return [];
	var bounds : Rect2 = Rect2();
	for primitive : Dictionary in primitives :
		var part : Rect2 = local * primitive.bounds;
		bounds = bounds.merge(part) if bounds.has_area() else part;
	return [{"primitives": primitives, "matrix": local, "bounds": bounds, "multiply": combined_mult,
		"add": combined_add, "mask_only": mask_only}];

func _append_object(output : Array, objects : Array, masks : Array, placement : Dictionary, mask_only : bool) -> void :
	var blend : int = 0 if mask_only else placement.blend;
	var filters : Array = [] if mask_only || placement.filters == null else placement.filters.entries;
	var background : Color = ZERO_COLOR if mask_only else placement.opaque_background;
	# 普通精灵共享父层背景
	if (masks.is_empty() && filters.is_empty() && blend < 2 && background.a <= 0.0) :
		output.append_array(objects);
		return;
	var group : Dictionary = _group(objects);
	group.masks = masks;
	group.blend = blend;
	group.filters = filters;
	group.background = background;
	for filter : Dictionary in filters :
		if (filter.has("blur")) :
			var pad : Vector2 = filter.blur * 0.5 * clampi(filter.passes, 0, 8) + filter.get("offset", Vector2.ZERO).abs();
			group.bounds = group.bounds.grow_individual(pad.x, pad.y, pad.x, pad.y);
	output.append(group);

func _group(entries : Array) -> Dictionary :
	var bounds : Rect2 = SwfCompositor.bounds_of(entries);
	return {"children": entries, "bounds": bounds, "background_bounds": bounds,
		"masks": [], "blend": 0, "filters": [], "background": ZERO_COLOR};
