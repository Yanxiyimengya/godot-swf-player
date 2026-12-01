@tool
class_name SwfRuntime extends RefCounted;

const Avm2 = preload("avm2/SwfAvm2.gd");
const Avm1 = preload("SwfAvm1.gd");
const MovieSource = preload("SwfMovieSource.gd");
const DisplayList = preload("SwfDisplayList.gd");
const Timeline = preload("../swf_phaser/SwfTimeline.gd");

enum ScriptMode { OFF, AUTO }

var time : float = 0.0;
var tick : int = -1;
var layouts : Dictionary = {};
var samples : Dictionary = {};
var _movies : Dictionary[String, SwfFilm] = {};
var _import_links : Dictionary = {};

func reset_imports() -> void :
	_movies.clear();
	_import_links.clear();

func resolve_import(film : SwfFilm, character : int) -> Dictionary :
	if (film.imported_symbols.is_empty()) :
		return {};
	var key : Array = [film.get_instance_id(), character];
	if (_import_links.has(key)) :
		return _import_links[key];
	var result : Dictionary = {};
	for entry : Dictionary in film.imported_symbols :
		if (!entry.symbols.has(character)) :
			continue;
		var path : String = MovieSource.script_dependency_path(entry.url, film.source_path);
		if (!path.is_empty() && !_movies.has(path) && _movies.size() < 64) :
			var loaded : Variant = MovieSource.read(path);
			_movies[path] = loaded if loaded is SwfFilm else null;
		var target : SwfFilm = _movies.get(path);
		var name : String = entry.symbols[character];
		if (target != null && target.exported_symbols.has(name)) :
			result = {"film": target, "character": target.exported_symbols[name]};
		break;
	_import_links[key] = result;
	return result;
var script_tick : int = -1;
var script_blocked : bool = false;
var script_jump : int = -1;
var script_generation : int = 0;
var _avm1 : Avm1;
var _avm2 : Avm2;
var _avm2_has_started : bool = false;
var _root_display : DisplayList;

func reset_scripts() -> void :
	_avm1 = null;
	_avm2 = null;
	_avm2_has_started = false;
	_root_display = null;
	script_tick = -1;
	script_blocked = false;
	script_jump = -1;
	script_generation += 1;

func execute_actions(actions : Array, command : Callable, trace_output : Callable) -> Error :
	if (_avm1 == null) :
		_avm1 = Avm1.new();
	var vm : Avm1 = _avm1;
	return vm.execute(actions, command, trace_output);

func start_avm2(film : SwfFilm, trace_output : Callable) -> Error :
	if (_avm2_has_started) :
		return _avm2.flush_loads(trace_output);
	if (film.abc_blocks.is_empty()) :
		return OK;
	var vm : Avm2 = Avm2.new();
	_avm2 = vm;
	_avm2_has_started = true;
	return vm.start(film, trace_output);

func run_avm2_frame(frame : int, trace_output : Callable) -> Error :
	return _avm2.run_frame(frame, trace_output) if _avm2 != null else OK;

func script_diagnostic() -> String :
	return _avm2.diagnostic if _avm2 != null else "";

func clear_script_pointer() -> void :
	if (_avm2 != null) :
		_avm2.clear_pointer();

func script_pointer(position : Vector2, pressed : int, trace_output : Callable) -> Error :
	return _avm2.pointer(position, pressed, trace_output) if _avm2 != null && !script_blocked else OK;

func script_key(code : int, event : InputEventKey, trace_output : Callable) -> Error :
	if (_avm2 == null || script_blocked) :
		return OK;
	return _avm2.key(code, event.unicode, event.pressed, event.shift_pressed,
		event.ctrl_pressed, event.alt_pressed, trace_output);

func finish_script_update() -> void :
	if (_avm2 != null && !script_blocked) :
		_avm2.finish_update();

func take_audio_commands() -> Array[Dictionary] :
	return _avm2.take_audio_commands() if _avm2 != null else [];

func script_render_revision() -> int :
	return _avm2.display.revision if _avm2 != null else 0;

func script_rectangles() -> Array[Dictionary] :
	return _avm2.render_commands() if _avm2 != null && !script_blocked else [];

func script_display_list(film : SwfFilm, frame : int) -> Variant :
	if (_avm2 == null || script_blocked || !film.frame_commands.has(0)) :
		return null;
	if (_root_display == null) :
		_root_display = DisplayList.new();
	return _root_display.apply(film.frame_commands[0], frame, film.symbol_classes);

func tick_at(rate : float) -> int :
	return floori(time * rate + 0.000001);

func frame_count(clip : Animation, rate : float) -> int :
	return maxi(1, roundi(clip.length * rate)) if clip != null else 1;

func frame_number(clip : Animation, rate : float, play_once : bool) -> int :
	var index : int = tick_at(rate);
	if (clip == null) :
		return index + 1;
	var count : int = frame_count(clip, rate);
	return (mini(index, count - 1) if play_once else posmod(index, count)) + 1;

func set_time(value : float, rate : float, force : bool, interpolate : bool) -> bool :
	var changed : bool = time != value;
	time = value;
	var next_tick : int = tick_at(rate);
	if (!force && tick == next_tick && !(interpolate && changed)) :
		return false;
	tick = next_tick;
	samples.clear();
	return true;

func layout(clip : Animation) -> Dictionary :
	if (! layouts.has(clip)) :
		layouts[clip] = Timeline.get_layout(clip);
	return layouts[clip];

func sample(clip : Animation, frame : int, film : SwfFilm, interpolate_frames : bool) -> Dictionary :
	var rate : float = film.frame_rate;
	var key : Array = [clip, frame];
	if (samples.has(key)) :
		return samples[key];
	var states : Dictionary = Timeline.sample(clip, layout(clip), frame / rate);
	if (interpolate_frames) :
		var position_in_frames : float = time * rate;
		var fraction : float = position_in_frames - floorf(position_in_frames + 0.000001);
		if (fraction > 0.000001 && frame + 1 < frame_count(clip, rate)) :
			_interpolate_display_list(clip, frame, states, fraction, rate);
	samples[key] = states;
	return states;

func _interpolate_display_list(clip : Animation, frame : int, states : Dictionary, weight : float, rate : float) -> void :
	for marker : StringName in clip.get_marker_names() :
		if (roundi(clip.get_marker_time(marker) * rate) == frame + 1) :
			return;
	var next_states : Dictionary = Timeline.sample(clip, layout(clip), (frame + 1) / rate);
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

