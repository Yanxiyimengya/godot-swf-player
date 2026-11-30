@tool
extends RefCounted;

const DEFAULT : Dictionary = {
	"character": 0, "matrix": Transform2D.IDENTITY, "multiply": Color.WHITE,
	"add": Color(0, 0, 0, 0), "ratio": 0, "instance_name": "", "clip_depth": 0,
	"blend": 0, "filters": null, "visible": true, "opaque_background": Color(0, 0, 0, 0),
	"birth_frame": 0,
};

var display : Dictionary = {};
var pending : Dictionary = {};
var keys : Dictionary = {};
var labels : Dictionary = {};
var sounds : Dictionary = {};
var frame : int = 0;

func place(depth : int, changes : Dictionary, move : bool) -> void :
	var before : Dictionary = display.get(depth, DEFAULT);
	var placement : Dictionary = (before if move else DEFAULT).duplicate();
	placement.merge(changes, true);
	if (! move || before.character != placement.character) :
		placement.birth_frame = frame;
	if (placement.character == 0) :
		return;
	display[depth] = placement;
	pending[depth] = placement;

func remove(depth : int, character : int = 0) -> void :
	if (! display.has(depth) || (character != 0 && display[depth].character != character)) :
		return;
	display.erase(depth);
	pending[depth] = DEFAULT;

func show_frame() -> void :
	for depth : int in pending :
		if (! keys.has(depth)) :
			keys[depth] = {};
		var depth_keys : Dictionary = keys[depth];
		var state : Dictionary = pending[depth];
		for property : String in DEFAULT :
			var value : Variant = state[property];
			if (! depth_keys.has(property)) :
				if (value == DEFAULT[property] && property != "character") :
					continue;
				depth_keys[property] = [[0, DEFAULT[property]]] if frame > 0 else [];
			var values : Array = depth_keys[property];
			if (values.is_empty() || values[-1][1] != value) :
				values.append([frame, value]);
	pending.clear();
	frame += 1;

func animation(rate : float, name : String, count : int) -> Animation :
	var result : Animation = Animation.new();
	result.resource_name = name;
	result.step = 1.0 / rate;
	result.length = maxf(frame, count) / rate;
	result.length = maxf(result.length, result.step);
	result.loop_mode = Animation.LOOP_LINEAR;
	var depths : Array = keys.keys();
	depths.sort();
	for depth : int in depths :
		for property : String in keys[depth] :
			var track : int = result.add_track(Animation.TYPE_VALUE);
			result.track_set_path(track, NodePath(".:depth_%05d/%s" % [depth, property]));
			result.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST);
			result.track_set_interpolation_loop_wrap(track, false);
			result.value_track_set_update_mode(track, Animation.UPDATE_DISCRETE);
			for key : Array in keys[depth][property] :
				result.track_insert_key(track, key[0] / rate, key[1]);
	for label : String in labels :
		if (! label.is_empty() && labels[label] < maxi(frame, count)) :
			result.add_marker(label, labels[label] / rate);
	if (! sounds.is_empty()) :
		var track : int = result.add_track(Animation.TYPE_METHOD);
		result.track_set_path(track, ^".");
		result.set_meta(&"swf_sound_track", track);
		for index : int in sounds :
			result.track_insert_key(track, index / rate, {"method": &"_play_swf_sounds", "args": [sounds[index]]});
	return result;

func add_sound(frame_index : int, event : Dictionary) -> void :
	if (! sounds.has(frame_index)) :
		sounds[frame_index] = [];
	sounds[frame_index].append(event);

static func get_layout(clip : Animation) -> Dictionary :
	var layout : Dictionary = {};
	if (clip == null) :
		return layout;
	for track in clip.get_track_count() :
		if (clip.track_get_type(track) != Animation.TYPE_VALUE || ! clip.track_is_enabled(track)) :
			continue;
		var path : NodePath = clip.track_get_path(track);
		if (path.get_subname_count() != 1) :
			continue;
		var property : String = String(path.get_subname(0));
		if (! property.begins_with("depth_")) :
			continue;
		var split : PackedStringArray = property.split("/", false, 1);
		if (split.size() != 2 || ! DEFAULT.has(split[1])) :
			continue;
		var depth : int = split[0].trim_prefix("depth_").to_int();
		if (! layout.has(depth)) :
			layout[depth] = {};
		layout[depth][split[1]] = track;
	return layout;

static func sample(clip : Animation, layout : Dictionary, time : float) -> Dictionary :
	var display_list : Dictionary = {};
	for depth : int in layout :
		var tracks : Dictionary = layout[depth];
		if (! tracks.has("character")) :
			continue;
		var character : int = sample_track(clip, tracks.character, time, 0);
		if (character == 0) :
			continue;
		var state : Dictionary = DEFAULT.duplicate();
		state.character = character;
		for property : String in tracks :
			if (property != "character") :
				state[property] = sample_track(clip, tracks[property], time, DEFAULT[property]);
		var char_track : int = tracks.character;
		var birth_track : int = tracks.get("birth_frame", -1);
		var constant : bool = clip.track_get_key_count(char_track) == 1;
		constant = constant && (birth_track == -1 || clip.track_get_key_count(birth_track) == 1);
		state.continuous = constant && state.birth_frame == 0;
		display_list[depth] = state;
	return display_list;

static func sample_track(clip : Animation, track : int, time : float, fallback : Variant) -> Variant :
	if (clip.value_track_get_update_mode(track) == Animation.UPDATE_CONTINUOUS) :
		var value : Variant = clip.value_track_interpolate(track, time);
		return fallback if value == null else value;
	var index : int = clip.track_find_key(track, time + 0.0000001, Animation.FIND_MODE_NEAREST);
	return clip.track_get_key_value(track, index) if index >= 0 else fallback;

