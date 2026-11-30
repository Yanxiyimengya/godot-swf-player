@tool
extends VBoxContainer;

@export var film : SwfFilm :
	set(value) :
		film = value;
		if (is_node_ready()) :
			_bind_film();

@onready var _viewport : SubViewport = $ViewportContainer/Viewport;
@onready var _sprite : SwfSprite2D = $ViewportContainer/Viewport/Sprite;
@onready var _slider : HSlider = $Controls/Frame;
@onready var _counter : Label = $Controls/Counter;
@onready var _play_button : Button = $Controls/Play;

func _ready() -> void :
	_bind_film();

func _bind_film() -> void :
	_play_button.set_pressed_no_signal(false);
	_toggle_playback(false);
	_play_button.disabled = film == null;
	_slider.editable = film != null;
	_sprite.swf_film = film;
	_sprite.current_frame = 1;
	_slider.set_value_no_signal(1.0);
	_slider.max_value = maxi(1, int(film.get(&"total_frame"))) if film != null else 1;
	_update_frame(1);
	_fit_stage();

func _fit_stage() -> void :
	if (_sprite == null || film == null) :
		return;
	var stage : Rect2 = film.get(&"stage_rect");
	if (!stage.has_area()) :
		return;
	var display_size : Vector2 = Vector2(_viewport.size);
	var factor : float = minf(display_size.x / stage.size.x, display_size.y / stage.size.y);
	_sprite.scale = Vector2.ONE * factor;
	_sprite.position = (display_size - stage.size * factor) * 0.5;

func _toggle_playback(value : bool) -> void :
	_sprite.playing = value;
	_play_button.text = tr("Stop") if value else tr("Play");

func _seek(value : float) -> void :
	_play_button.button_pressed = false;
	_sprite.current_frame = int(value);

func _update_frame(frame : int) -> void :
	_slider.set_value_no_signal(frame);
	_counter.text = "%d / %d" % [frame, int(_slider.max_value)] if film != null else "0 / 0";
