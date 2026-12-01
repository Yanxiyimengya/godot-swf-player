@tool
class_name SwfPlayerCanvas extends Control;

const MovieSource = preload("SwfMovieSource.gd");

signal swf_frame_changed(frame : int);
signal animation_finished;
signal button_clicked(instance_path : String);
signal script_trace(message : String);
signal script_failed(error : int, frame : int);

@export var swf_film : SwfFilm :
	set(value) :
		swf_film = value;
		if (_sprite != null) :
			_sprite.swf_film = value;
			_layout_movie();

@export var autoplay : bool = true;
@export var input_enabled : bool = true :
	set(value) :
		input_enabled = value;
		_sync_input();

@export var script_mode : SwfRuntime.ScriptMode = SwfRuntime.ScriptMode.AUTO :
	set(value) :
		script_mode = value;
		if (_sprite != null) :
			_sprite.script_mode = value;

var _sprite : SwfSprite2D;

func _ready() -> void :
	_sprite = SwfSprite2D.new();
	_sprite.centered = false;
	_sprite.swf_film = swf_film;
	_sprite.script_mode = script_mode;
	_sprite.clip_to_stage = true;
	_sprite.draw_stage_background = true;
	_sprite.swf_frame_changed.connect(swf_frame_changed.emit);
	_sprite.animation_finished.connect(animation_finished.emit);
	_sprite.script_trace.connect(script_trace.emit);
	_sprite.script_failed.connect(script_failed.emit);
	add_child(_sprite, false, Node.INTERNAL_MODE_BACK);
	resized.connect(_layout_movie);
	mouse_exited.connect(_pointer_exited);
	_sync_input();
	_layout_movie();
	if (autoplay && !Engine.is_editor_hint()) :
		play();

func play() -> void :
	if (_sprite != null) :
		_sprite.play();

func pause() -> void :
	if (_sprite != null) :
		_sprite.pause();

func stop() -> void :
	if (_sprite != null) :
		_sprite.stop();

func get_script_diagnostic() -> String :
	return _sprite.get_script_diagnostic() if _sprite != null else "";

## Opens an imported project SWF or reads an external SWF file.
func load_swf(path : String) -> Error :
	return _set_loaded_film(MovieSource.read(path));

## Loads an in-memory movie. The logical source provides a base for relative resources.
func load_swf_bytes(bytes : PackedByteArray, source : String = "") -> Error :
	return _set_loaded_film(MovieSource.decode(bytes, source));

## Resolves a secondary movie without replacing this player's root movie.
func read_relative_swf(path : String) -> Variant :
	return MovieSource.read(path, swf_film.source_path if swf_film != null else "");

func _set_loaded_film(result : Variant) -> Error :
	if (result is int) :
		return result;
	swf_film = result;
	return OK;

func _sync_input() -> void :
	if (_sprite == null) :
		return;
	var enabled : bool = input_enabled && !Engine.is_editor_hint();
	_sprite.button_input_enabled = enabled;
	mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE;
	focus_mode = Control.FOCUS_CLICK if enabled else Control.FOCUS_NONE;
	if (!enabled && has_focus()) :
		release_focus();

func _layout_movie() -> void :
	if (_sprite == null || swf_film == null || !swf_film.stage_rect.has_area()) :
		return;
	var stage_size : Vector2 = swf_film.stage_rect.size.ceil().max(Vector2.ONE);
	var ratio : float = minf(size.x / stage_size.x, size.y / stage_size.y);
	_sprite.visible = ratio > 0.0;
	if (ratio > 0.0) :
		_sprite.scale = Vector2.ONE * ratio;
		_sprite.position = (size - stage_size * ratio) * 0.5;

func _gui_input(event : InputEvent) -> void :
	if (_sprite == null || !_sprite.visible || !input_enabled || Engine.is_editor_hint()) :
		return;
	if (event is InputEventKey) :
		var code : int = _flash_key_code(event.keycode);
		if (code != 0) :
			_sprite.script_key(code, event);
	elif (event is InputEventMouseMotion) :
		_sprite.button_pointer(_sprite.transform.affine_inverse() * event.position);
	elif (event is InputEventMouseButton && event.button_index == MOUSE_BUTTON_LEFT) :
		var hit : String = _sprite.button_pointer(_sprite.transform.affine_inverse() * event.position, int(event.pressed));
		if (!hit.is_empty()) :
			button_clicked.emit(hit);
		accept_event();

func _flash_key_code(key : Key) -> int :
	if (key >= KEY_SPACE && key <= KEY_Z) :
		return int(key);
	match key :
		KEY_BACKSPACE: return 8;
		KEY_TAB: return 9;
		KEY_ENTER, KEY_KP_ENTER: return 13;
		KEY_SHIFT: return 16;
		KEY_CTRL: return 17;
		KEY_ALT: return 18;
		KEY_ESCAPE: return 27;
		KEY_PAGEUP: return 33;
		KEY_PAGEDOWN: return 34;
		KEY_END: return 35;
		KEY_HOME: return 36;
		KEY_LEFT: return 37;
		KEY_UP: return 38;
		KEY_RIGHT: return 39;
		KEY_DOWN: return 40;
		KEY_INSERT: return 45;
		KEY_DELETE: return 46;
		_: return 0;

func _pointer_exited() -> void :
	if (_sprite != null) :
		_sprite.button_pointer(Vector2.INF);
