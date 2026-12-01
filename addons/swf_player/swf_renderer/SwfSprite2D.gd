@tool
@icon("../icons/swf_sprite_2d.svg")
class_name SwfSprite2D extends Sprite2D;

signal swf_frame_changed(frame : int);
signal animation_finished;
signal script_trace(message : String);
signal script_failed(error : int, frame : int);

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
				if (speed > 0.0 && _runtime.time >= clip.length) :
					seek(0.0);
				elif (speed < 0.0 && _runtime.time <= 0.0) :
					seek(clip.length);
		if (_audio != null) :
			_audio.pause(! playing);
		_sync_processing();

## 在原始 SWF 帧之间平滑变换、颜色和形变
@export var interpolate_frames : bool = false :
	set(value) :
		interpolate_frames = value;
		_runtime.samples.clear();
		_invalidate();

@export var script_mode : SwfRuntime.ScriptMode = SwfRuntime.ScriptMode.OFF :
	set(value) :
		if (script_mode == value) :
			return;
		script_mode = value;
		_reset_scripts();
		seek(0.0);

@export var play_once : bool = false;
@export var speed : float = 1.0;
## Largest timeline advance a single rendered frame may perform.
@export_range(0.001, 1.0, 0.001) var max_frame_step : float = 0.05;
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
		return _runtime.time;
	set(value) :
		if (! is_finite(value)) :
			return;
		_set_time(maxf(value, 0.0), true);

var _runtime : SwfRuntime = SwfRuntime.new();
var _grid_mask : Array = [];
var _script_meshes : Dictionary = {};
var _button_hits : Array[Dictionary] = [];
var _button_over : String = "";
var _button_down : String = "";

## Enables collection of Flash button hit regions for the input host.
var button_input_enabled : bool = false :
	set(value) :
		button_input_enabled = value;
		if (!value) :
			_button_over = "";
			_button_down = "";
			_button_hits.clear();
			_runtime.clear_script_pointer();
		_invalidate();

var _dirty : bool = false;
var _assets : Assets;
var _import_assets : Dictionary[int, Assets] = {};
var _compositor : SwfCompositor;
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
	_runtime.set_bitmap_render_parent(RID());
	_dirty = false;

func _process(delta : float) -> void :
	if (_audio != null) :
		_audio.update(absf(speed));
		_runtime.report_audio_state(_audio.positions(), _audio.take_finished());
		if (_audio.voices.is_empty()) :
			_audio = null;
			_sync_processing();
	if (playing) :
		# A slow frame must not make the next frame replay more timeline than the
		# renderer can afford; capping the step keeps playback stable instead of
		# entering an ever growing catch-up loop.
		advance(minf(delta, max_frame_step));
	if (! _dirty && _compositor != null && is_visible_in_tree()) :
		var viewport_matrix : Transform2D = _viewport_matrix();
		var region : Rect2 = _visible_region(viewport_matrix * _compositor.root.transform);
		if (_compositor.is_outside(region) != _compositor.drawing_suppressed || (_compositor.pass_cursor > 0
				&& _compositor.update_pixel_scale(_offscreen_pixel_scale(viewport_matrix)))) :
			_invalidate();
	# Drain even while paused so commands cannot pile up and burst on resume.
	if (As3Object.trace_audio) :
		As3Object.trace_frame += 1;
	_runtime.sync_audio_transforms();
	_apply_script_audio();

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
	return _runtime.frame_count(clip, _rate());

func _frame_number() -> int :
	return _runtime.frame_number(_clip(), _rate(), play_once);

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
	var tick : int = floori(_runtime.time * _rate() + 0.000001);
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
	_reset_scripts();
	seek(0.0);

func restart() -> void :
	_reset_scripts();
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
	var target : float = _runtime.time + delta * (1.0 if ignore_speed else speed);
	if (playing && !ignore_speed && target >= _runtime.time && _advance_scripts(target)) :
		return;
	if (playing && ! ignore_speed && target >= _runtime.time && speed > 0.0) :
		_advance_audio(target);
	if (play_once && ((target >= clip.length && target > _runtime.time) || (target < 0.0 && target < _runtime.time))) :
		timeline_time = clampf(target, 0.0, clip.length);
		if (playing) :
			pause();
			animation_finished.emit();
	elif (target < 0.0) :
		timeline_time = fposmod(target, clip.length);
	else :
		_set_time(target, false);

func get_script_diagnostic() -> String :
	return _runtime.script_diagnostic();

func _reset_scripts() -> void :
	_runtime.reset_scripts();

func _advance_scripts(target : float) -> bool :
	if (script_mode == SwfRuntime.ScriptMode.OFF || _runtime.script_blocked || Engine.is_editor_hint()) :
		_apply_script_audio();
		return false;
	if (swf_film.uses_avm2 || ! swf_film.abc_blocks.is_empty()) :
		var generation : int = _runtime.script_generation;
		var revision : int = _runtime.script_render_revision();
		var status : Error = _runtime.start_avm2(swf_film, script_trace.emit, self);
		if (_runtime.script_generation != generation) :
			return true;
		if (status != OK) :
			_runtime.script_blocked = true;
			script_failed.emit(status, current_frame);
			_apply_script_audio();
			return false;
		var through : int = floori(target * _rate() + 0.000001);
		var count : int = _frame_count(_clip());
		if (play_once) :
			through = mini(through, count - 1);
		var frame_budget_usec : int = int(800000.0 / maxf(1.0, _rate()));
		var tick_started_usec : int = Time.get_ticks_usec();
		for tick : int in range(maxi(_runtime.script_tick + 1, _runtime.tick_at(_rate())), mini(through, _runtime.tick_at(_rate()) + 240) + 1) :
			_runtime.script_tick = tick;
			status = _runtime.run_avm2_frame(posmod(tick, count), script_trace.emit);
			if (_runtime.script_generation != generation) :
				return true;
			if (status != OK) :
				_runtime.script_blocked = true;
				script_failed.emit(status, posmod(tick, count) + 1);
				break;
			# Apply audio per tick so catch-up frames keep sound timing instead of
			# flushing a whole backlog at the end.
			_apply_script_audio();
			# Prevent catch-up death spiral: if one tick already consumed >80% of the frame budget, stop advancing this frame.
			if (Time.get_ticks_usec() - tick_started_usec >= frame_budget_usec) :
				break;
		_runtime.set_profile_tag("frame", current_frame);
		_runtime.set_profile_tag("playing", playing);
		_runtime.finish_script_update();
		_apply_script_audio();
		if (revision != _runtime.script_render_revision()) :
			_invalidate();
		return false;
	var actions : Dictionary = swf_film.frame_actions.get(character_id, {});
	if (actions.is_empty()) :
		return false;
	var count : int = _frame_count(_clip());
	var through : int = floori(target * _rate() + 0.000001);
	if (play_once) :
		through = mini(through, count - 1);
	for tick : int in range(maxi(_runtime.script_tick + 1, _runtime.tick_at(_rate())), mini(through, _runtime.tick_at(_rate()) + 240) + 1) :
		_runtime.script_tick = tick;
		var frame : int = posmod(tick, count);
		if (! actions.has(frame)) :
			continue;
		var generation : int = _runtime.script_generation;
		_set_time(tick / _rate(), false);
		if (_runtime.script_generation != generation) :
			return true;
		_runtime.script_jump = -1;
		var result : Error = _runtime.execute_actions(actions[frame], _script_command.bind(frame), script_trace.emit);
		if (_runtime.script_generation != generation) :
			return true;
		if (result != OK) :
			_runtime.script_blocked = true;
			script_failed.emit(result, frame + 1);
			return true;
		if (_runtime.script_jump >= 0) :
			var destination : int = clampi(_runtime.script_jump, 0, count - 1);
			_runtime.script_tick = destination - int(destination != frame);
			seek(destination / _rate());
			return true;
		if (! playing) :
			return true;
	return false;

func _script_command(opcode : int, operand : Variant, frame : int) -> void :
	match opcode :
		0x04: _runtime.script_jump = frame + 1;
		0x05: _runtime.script_jump = maxi(frame - 1, 0);
		0x06: play();
		0x07: pause();
		0x81: _runtime.script_jump = operand;
		0x8c:
			var clip : Animation = _clip();
			if (clip.has_marker(operand)) :
				_runtime.script_jump = roundi(clip.get_marker_time(operand) * _rate());

func set_symbol(symbol_name : String) -> bool :
	if (swf_film == null || ! swf_film.symbols.has(symbol_name)) :
		return false;
	character_id = swf_film.symbols[symbol_name];
	return true;

func _set_time(value : float, force : bool) -> void :
	var previous : int = current_frame;
	if (_runtime.set_time(value, _rate(), force, interpolate_frames)) :
		_invalidate();
		if (previous != current_frame) :
			swf_frame_changed.emit(current_frame);

func _sync_processing() -> void :
	set_process(swf_film != null || _audio != null);

func _film_changed() -> void :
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
	_runtime.layouts.clear();
	_runtime.samples.clear();
	notify_property_list_changed();
	_invalidate();

func _rebind() -> void :
	_runtime.reset_imports();
	_button_hits.clear();
	_button_over = "";
	_button_down = "";
	_reset_scripts();
	_clear_audio();
	_release_renderer();
	_runtime.layouts.clear();
	_runtime.samples.clear();
	var uses_device_strokes : bool = false;
	if (swf_film != null) :
		for shape : Dictionary in swf_film.shapes.values() :
			if (shape.get("device_strokes", false)) :
				uses_device_strokes = true;
				break;
	set_notify_transform(uses_device_strokes);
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
	_script_meshes.clear();
	_import_assets.clear();

func _apply_script_audio() -> void :
	var commands : Array[Dictionary] = _runtime.take_audio_commands();
	if (commands.is_empty() || !audio_enabled || !is_inside_tree()) :
		return;
	var now : int = Time.get_ticks_msec();
	for command : Dictionary in commands :
		# Drop only stale one-shot SFX that waited through a stall; never drop
		# stop, volume/transform updates (fades), or music plays.
		var is_stop : bool = command.get("stop", false);
		var is_transform : bool = command.get("transform", false);
		if (!is_stop && !is_transform && now - int(command.get("queued_ms", now)) > 500) :
			var sdata : Dictionary = command.get("data", {});
			var is_music : bool = int(command.get("loops", 1)) > 1 || float(sdata.get("length", 0.0)) > 5.0;
			if (!is_music) :
				continue;
		var id : int = -1000000 - int(command.channel);
		if (As3Object.trace_audio) :
			print("ATRACE f=", As3Object.trace_frame, " apply ch=", command.channel, " stop=",
				command.get("stop", false), " transform=", command.get("transform", false),
				" play=", command.has("data"), " vol=", command.get("volume", -1.0),
				" age=", now - int(command.get("queued_ms", now)));
		if (command.get("stop", false)) :
			if (_audio != null) :
				_audio.event(id, {}, {"stop": true}, "avm2", speed, audio_bus);
		elif (command.get("transform", false)) :
			if (_audio != null) :
				_audio.set_volume(id, command.volume, command.pan);
		else :
			if (_audio == null) :
				_audio = AudioPlayback.new(self);
			_audio.event(id, command.data, command, "avm2", speed, audio_bus);

func _clear_audio() -> void :
	if (_audio != null) :
		_audio.clear();
		_audio = null;
	_runtime.reset_audio_state();
	_audio_tick = floori(_runtime.time * _rate() + 0.000001) - 1;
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
	var states : Dictionary = Timeline.sample(clip, _layout(clip), frame / _rate());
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
		_assets = Assets.new(swf_film);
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
	_runtime.samples.clear();
	_button_hits.clear();
	var entries : Array;
	var clip : Animation = _clip();
	if (clip != null) :
		var frame : int = current_frame - 1;
		var tick : int = floori(_runtime.time * _rate() + 0.000001);
		entries = _collect_timeline(clip, frame, tick, Transform2D.IDENTITY, Color.WHITE, ZERO_COLOR, false, 0);
	else :
		var state : Dictionary = Timeline.DEFAULT.duplicate();
		state.character = character_id;
		entries = _collect_object(state, 0, Transform2D.IDENTITY, Color.WHITE, ZERO_COLOR, false, 0);
	entries.append_array(_script_render_entries());
	_compositor.render(entries, stage, clip_to_stage, background, display_transform, should_crop, crop, _clip_uv, region);
	var bitmap_parent : Viewport = get_viewport() if _compositor.order.is_empty() else _compositor.order[0].viewport;
	_runtime.set_bitmap_render_parent(bitmap_parent.get_viewport_rid());

func _script_render_entries() -> Array :
	return _script_entries(_runtime.script_rectangles());

func _script_entries(commands : Array) -> Array :
	var entries : Array = [];
	for command : Dictionary in commands :
		if (command.has("children")) :
			var group : Dictionary = _group(_script_entries(command.children));
			var filters : Array = command.get("filters", []);
			group.filters = filters;
			group.blend = command.get("blend", 0);
			var mask_cmds : Array = command.get("masks", []);
			if (!mask_cmds.is_empty()) :
				group.masks = _script_entries(mask_cmds);
			for filter : Dictionary in filters :
				if (filter.has("blur")) :
					var pad : Vector2 = filter.blur * 0.5 * filter.get("passes", 1);
					var off : Vector2 = filter.get("offset", Vector2.ZERO);
					group.bounds = group.bounds.grow_individual(
						pad.x + maxf(0.0, -off.x), pad.y + maxf(0.0, -off.y),
						pad.x + maxf(0.0, off.x), pad.y + maxf(0.0, off.y));
			entries.append(group);
			continue;
		if (command.has("graphics_batches")) :
			var gkey : Variant = command.get("graphics_key");
			if (!_script_meshes.has(gkey)) :
				if (_script_meshes.size() >= 128) :
					_script_meshes.clear();
				var gparts : Array = [];
				for batch : Dictionary in command.graphics_batches :
					_assets.append_primitive(gparts, batch.vertices, batch.fill, 0.0);
				_script_meshes[gkey] = gparts;
			entries.append({"primitives": _script_meshes[gkey], "matrix": command.get("matrix", Transform2D.IDENTITY),
				"bounds": command.get("rect", Rect2()), "multiply": command.get("multiply", Color.WHITE),
				"add": command.get("add", ZERO_COLOR), "mask_only": false});
			continue;
		if (command.has("shape_primitives")) :
			var shape_mat : Transform2D = command.get("matrix", Transform2D.IDENTITY);
			var shape_bounds : Rect2 = command.get("rect", Rect2());
			entries.append({"primitives": command.shape_primitives, "matrix": shape_mat, "bounds": shape_bounds,
				"multiply": command.get("multiply", Color.WHITE), "add": command.get("add", ZERO_COLOR), "mask_only": false});
			continue;
		var rectangle : Rect2 = command.rect;
		if (command.has("text")) :
			entries.append({"text": command.text, "bounds": rectangle, "size": command.size,
				"color": command.color, "align": command.align});
			continue;
		var texture : Texture2D = command.get("texture");
		var color : Color = command.get("color", Color.WHITE);
		if (!rectangle.has_area() || color.a <= 0.0) :
			continue;
		var key : Variant = texture.get_instance_id() if texture != null else color;
		if (!_script_meshes.has(key)) :
			if (_script_meshes.size() >= 128) :
				_script_meshes.clear();
			var parts : Array = [];
			var fill : Dictionary = {"type": 0, "color": color};
			if (texture != null) :
				var inverse_size : Vector2 = Vector2.ONE / texture.get_size();
				fill = {"type": 65, "texture": texture, "premultiplied": command.get("premultiplied", false),
					"matrix": Transform2D(Vector2(inverse_size.x, 0), Vector2(0, inverse_size.y), Vector2.ZERO)};
			_assets.append_primitive(parts, PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE,
				Vector2.ZERO, Vector2.ONE, Vector2.DOWN]), fill, 0.0);
			_script_meshes[key] = parts;
		var transform : Transform2D = command.get("matrix",
			Transform2D(Vector2(rectangle.size.x, 0), Vector2(0, rectangle.size.y), rectangle.position));
		entries.append({"primitives": _script_meshes[key], "matrix": transform, "bounds": rectangle,
			"multiply": command.get("multiply", Color.WHITE), "add": command.get("add", ZERO_COLOR), "mask_only": false});
	return entries;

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
	return _runtime.layout(clip);

func _sample_display_list(clip : Animation, frame : int) -> Dictionary :
	if (character_id == 0 && clip == _clip()) :
		var live : Variant = _runtime.script_display_list(swf_film, frame);
		if (live is Dictionary) :
			return live;
	return _runtime.sample(clip, frame, swf_film, interpolate_frames);

func _assets_for(movie : SwfFilm) -> Assets :
	if (movie == swf_film) :
		return _assets;
	var id : int = movie.get_instance_id();
	if (!_import_assets.has(id)) :
		_import_assets[id] = Assets.new(movie);
	return _import_assets[id];

func _collect_timeline(clip : Animation, frame : int, tick : int, matrix : Transform2D,
		mult : Color, add : Color, mask_only : bool, nesting : int, inside_layer : bool = false, path : String = "", movie : SwfFilm = null) -> Array :
	if (movie == null) :
		movie = swf_film;
	var states : Dictionary = _sample_display_list(clip, frame) if movie == swf_film else _runtime.sample(clip, frame, movie, interpolate_frames);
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
		var child_path : String = "%s/%d:%d:%d" % [path, depth, placement.character, placement.get("instance_id", placement.birth_frame)] if button_input_enabled && !mask_only && !is_mask else "";
		var hit_start : int = _button_hits.size();
		var objects : Array = _collect_object(placement, child_tick, matrix, mult, add, mask_only || is_mask, nesting, inside_layer, child_path, movie);
		var active_masks : Array = [];
		for mask : Dictionary in masks :
			if (depth <= mask.end) :
				active_masks.append(mask.entry);
		if (is_mask) :
			masks.append({"end": placement.clip_depth, "entry": _group(objects)});
		else :
			for index : int in range(hit_start, _button_hits.size()) :
				_button_hits[index].masks.append_array(active_masks);
		if (!is_mask && !objects.is_empty()) :
			_append_object(output, objects, active_masks, placement, mask_only);
	return output;

func _collect_object(placement : Dictionary, tick : int, matrix : Transform2D, mult : Color,
		add : Color, mask_only : bool, nesting : int, inside_layer : bool = false, path : String = "", movie : SwfFilm = null) -> Array :
	if (nesting >= MAX_NESTING) :
		return [];
	if (movie == null) :
		movie = swf_film;
	var id : int = placement.character;
	if (!movie.imported_symbols.is_empty()) :
		var link : Dictionary = _runtime.resolve_import(movie, id);
		if (!link.is_empty()) :
			var imported : Dictionary = placement.duplicate();
			imported.character = link.character;
			return _collect_object(imported, tick, matrix, mult, add, mask_only, nesting + 1, inside_layer, path, link.film);
	if (movie.scaling_grids.has(id) && !placement.get("scaled_grid", false)) :
		return _collect_scaling_grid(placement, tick, matrix, mult, add, mask_only, nesting, inside_layer, path, movie);
	var local : Transform2D = matrix * placement.matrix;
	if (absf(local.determinant()) < 0.00000001) :
		return [];
	var combined_mult : Color = mult * placement.multiply;
	var combined_add : Color = add + mult * placement.add;
	var layer : bool = inside_layer || placement.blend == 2;
	var clip : Animation = movie.get_clip(id) if id > 0 else null;
	if (clip != null) :
		var frame : int = posmod(tick, _runtime.frame_count(clip, movie.frame_rate));
		return _collect_timeline(clip, frame, tick, local, combined_mult, combined_add, mask_only, nesting + 1, layer, path, movie);
	if (movie.static_symbols.has(id)) :
		var output : Array = [];
		var parts : Array = movie.static_symbols[id];
		if (button_input_enabled && !path.is_empty() && movie.buttons.has(id)) :
			var states : Array = movie.buttons[id];
			var hits : Array = [];
			for child : Dictionary in states[3] :
				hits.append_array(_collect_object(child, tick, local, combined_mult, combined_add, true, nesting + 1, layer, "", movie));
			if (!hits.is_empty()) :
				_button_hits.append({"path": path, "id": id, "film": movie, "entries": hits, "masks": []});
			var index : int = 0;
			if (path == _button_over) :
				index = 2 if path == _button_down else 1;
			parts = states[index];
		for child : Dictionary in parts :
			if (! layer && ! mask_only && child.blend in [11, 12]) :
				continue;
			var objects : Array = _collect_object(child, tick, local, combined_mult, combined_add, mask_only, nesting + 1, layer, "", movie);
			if (! objects.is_empty()) :
				_append_object(output, objects, [], child, mask_only);
		return output;
	var provider : Assets = _assets_for(movie);
	var primitives : Array = provider.primitives(id, placement.ratio, _screen_matrix * local);
	if (primitives.is_empty()) :
		return [];
	var bounds : Rect2 = Rect2();
	for primitive : Dictionary in primitives :
		var part : Rect2 = local * primitive.bounds;
		bounds = bounds.merge(part) if bounds.has_area() else part;
	return [{"primitives": primitives, "matrix": local, "bounds": bounds, "multiply": combined_mult,
		"add": combined_add, "mask_only": mask_only, "assets": provider}];

func _collect_scaling_grid(placement : Dictionary, tick : int, matrix : Transform2D, mult : Color,
		add : Color, mask_only : bool, nesting : int, inside_layer : bool, path : String, movie : SwfFilm) -> Array :
	var child : Dictionary = placement.duplicate();
	child.scaled_grid = true;
	child.matrix = Transform2D.IDENTITY;
	var native : Transform2D = placement.matrix;
	var scale : Vector2 = Vector2(native.x.length(), native.y.length());
	var entries : Array = _collect_object(child, tick, Transform2D.IDENTITY, mult, add, mask_only, nesting, inside_layer, "", movie);
	var bounds : Rect2 = SwfCompositor.bounds_of(entries);
	var grid : Rect2 = movie.scaling_grids[placement.character];
	if (!bounds.has_area() || !grid.has_area() || !bounds.encloses(grid)
			|| minf(scale.x, scale.y) < 0.000001 || scale.is_equal_approx(Vector2.ONE)) :
		child.matrix = native;
		return _collect_object(child, tick, matrix, mult, add, mask_only, nesting, inside_layer, path, movie);
	var x : Array[float] = [bounds.position.x, grid.position.x, grid.end.x, bounds.end.x];
	var y : Array[float] = [bounds.position.y, grid.position.y, grid.end.y, bounds.end.y];
	var dx : Array[float] = _scale_grid_axis(x, scale.x);
	var dy : Array[float] = _scale_grid_axis(y, scale.y);
	var base : Transform2D = matrix * Transform2D(native.x / scale.x, native.y / scale.y, native.origin);
	var slices : Array = [];
	for row : int in range(3) :
		for column : int in range(3) :
			var source : Rect2 = Rect2(Vector2(x[column], y[row]), Vector2(x[column + 1] - x[column], y[row + 1] - y[row]));
			var destination : Rect2 = Rect2(Vector2(dx[column], dy[row]), Vector2(dx[column + 1] - dx[column], dy[row + 1] - dy[row]));
			if (!source.has_area() || !destination.has_area()) :
				continue;
			var stretch : Vector2 = destination.size / source.size;
			child.matrix = Transform2D(Vector2(stretch.x, 0), Vector2(0, stretch.y), destination.position - source.position * stretch);
			var first_hit : int = _button_hits.size();
			var parts : Array = _collect_object(child, tick, base, mult, add, mask_only, nesting, inside_layer, path, movie);
			var mask : Dictionary = _scaling_grid_mask(base, destination);
			for index : int in range(first_hit, _button_hits.size()) :
				_button_hits[index].masks.append(mask);
			var section : Dictionary = _group(parts);
			section.bounds = section.bounds.intersection(mask.bounds);
			section.masks = [mask];
			if (section.bounds.has_area()) :
				slices.append(section);
	return slices;

func _scale_grid_axis(source : Array[float], scale : float) -> Array[float] :
	var begin : float = source[0] * scale;
	var end : float = source[3] * scale;
	var leading : float = source[1] - source[0];
	var trailing : float = source[3] - source[2];
	var edge_scale : float = minf(1.0, (end - begin) / (leading + trailing)) if leading + trailing > 0.0 else 1.0;
	var center_begin : float = begin + leading * edge_scale;
	return [begin, center_begin, maxf(center_begin, end - trailing * edge_scale), end];

func _scaling_grid_mask(base : Transform2D, rectangle : Rect2) -> Dictionary :
	if (_grid_mask.is_empty()) :
		_assets.append_primitive(_grid_mask, PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE,
			Vector2.ZERO, Vector2.ONE, Vector2.DOWN]), {"type": 0, "color": Color.WHITE}, 0.0);
	var transform : Transform2D = base * Transform2D(Vector2(rectangle.size.x, 0), Vector2(0, rectangle.size.y), rectangle.position);
	return {"primitives": _grid_mask, "matrix": transform, "bounds": base * rectangle,
		"multiply": Color.WHITE, "add": ZERO_COLOR, "mask_only": true};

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

## Receives pointer events in the same local coordinates used by the sprite.
func button_pointer(position : Vector2, pressed : int = -1) -> String :
	if (!button_input_enabled || swf_film == null) :
		return "";
	var hit : String = "";
	var button_id : int = 0;
	var button_film : SwfFilm;
	var stage_position : Vector2 = _current_display_transform().affine_inverse() * position if position.is_finite() else Vector2.INF;
	if (stage_position.is_finite() || pressed >= 0) :
		var revision : int = _runtime.script_render_revision();
		var generation : int = _runtime.script_generation;
		var pointer : Vector2 = stage_position if swf_film.stage_rect.has_point(stage_position) else Vector2.INF;
		var status : Error = _runtime.script_pointer(pointer, pressed, script_trace.emit);
		if (_runtime.script_generation != generation) :
			return "";
		if (status != OK) :
			_runtime.script_blocked = true;
			script_failed.emit(status, current_frame);
			return "";
		_apply_script_audio();
		if (revision != _runtime.script_render_revision()) :
			_invalidate();
	if (swf_film.stage_rect.has_point(stage_position)) :
		for index : int in range(_button_hits.size() - 1, -1, -1) :
			var record : Dictionary = _button_hits[index];
			if (!_hit_entries(record.entries, stage_position)) :
				continue;
			if (_hit_masks(record.masks, stage_position)) :
				hit = record.path;
				button_id = record.id;
				button_film = record.film;
				break;
	var clicked : String = hit if pressed == 0 && hit == _button_down else "";
	if (hit != _button_over || pressed >= 0) :
		_button_over = hit;
		if (pressed >= 0) :
			_button_down = hit if pressed == 1 else "";
		_invalidate();
	if (!clicked.is_empty() && button_film == swf_film) :
		_run_button_release(button_id);
	return clicked;

func _run_button_release(button_id : int) -> void :
	if (script_mode == SwfRuntime.ScriptMode.OFF || _runtime.script_blocked || Engine.is_editor_hint()
			|| swf_film.uses_avm2 || !swf_film.abc_blocks.is_empty() || !swf_film.button_release_actions.has(button_id)) :
		return;
	var frame : int = current_frame - 1;
	_runtime.script_jump = -1;
	var generation : int = _runtime.script_generation;
	var result : Error = _runtime.execute_actions(swf_film.button_release_actions[button_id],
		_script_command.bind(frame), script_trace.emit);
	if (_runtime.script_generation != generation) :
		return;
	if (result != OK) :
		_runtime.script_blocked = true;
		script_failed.emit(result, frame + 1);
	elif (_runtime.script_jump >= 0) :
		var destination : int = clampi(_runtime.script_jump, 0, _frame_count(_clip()) - 1);
		_runtime.script_tick = destination - 1;
		seek(destination / _rate());

func script_key(code : int, event : InputEventKey) -> void :
	if (!button_input_enabled) :
		return;
	var generation : int = _runtime.script_generation;
	var revision : int = _runtime.script_render_revision();
	var status : Error = _runtime.script_key(code, event, script_trace.emit);
	if (_runtime.script_generation != generation) :
		return;
	if (status != OK) :
		_runtime.script_blocked = true;
		script_failed.emit(status, current_frame);
	else :
		_apply_script_audio();
	if (revision != _runtime.script_render_revision() || status != OK) :
		_invalidate();

func _hit_entries(entries : Array, position : Vector2) -> bool :
	for entry : Dictionary in entries :
		if (!entry.bounds.grow(0.0001).has_point(position)) :
			continue;
		if (entry.has("children")) :
			if (_hit_entries(entry.children, position) && _hit_masks(entry.masks, position)) :
				return true;
			continue;
		var local : Vector2 = entry.matrix.affine_inverse() * position;
		for primitive : Dictionary in entry.primitives :
			var mesh : ArrayMesh = primitive.mesh;
			var vertices : PackedVector2Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX];
			for index : int in range(0, vertices.size() - 2, 3) :
				if (_inside_hit_triangle(local, vertices[index], vertices[index + 1], vertices[index + 2])) :
					return true;
	return false;

func _inside_hit_triangle(point : Vector2, a : Vector2, b : Vector2, c : Vector2) -> bool :
	var winding : float = (b - a).cross(c - a);
	if (is_zero_approx(winding)) :
		return false;
	var direction : float = signf(winding);
	# A point on a shared triangulation edge still hits the filled shape.
	return direction * (b - a).cross(point - a) >= -0.00001 \
		&& direction * (c - b).cross(point - b) >= -0.00001 \
		&& direction * (a - c).cross(point - c) >= -0.00001;

func _hit_masks(masks : Array, position : Vector2) -> bool :
	for mask : Dictionary in masks :
		if (!_hit_entries([mask], position)) :
			return false;
	return true;
