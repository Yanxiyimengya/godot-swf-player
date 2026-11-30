@tool
extends VBoxContainer;

var _sprite : SWFSprite2D;
var _viewport : SubViewport;
var _slider : HSlider;
var _counter : Label;
var _play_button : Button;

func _init(film : SWFFilm) -> void :
	var viewport_container : SubViewportContainer = SubViewportContainer.new();
	viewport_container.custom_minimum_size.y = 160.0;
	viewport_container.stretch = true;
	viewport_container.mouse_filter = Control.MOUSE_FILTER_IGNORE;
	add_child(viewport_container);

	_viewport = SubViewport.new();
	_viewport.world_2d = World2D.new();
	_viewport.transparent_bg = true;
	_viewport.disable_3d = true;
	_viewport.gui_disable_input = true;
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE;
	viewport_container.add_child(_viewport);
	_viewport.size_changed.connect(_fit_stage);

	_sprite = SWFSprite2D.new();
	_sprite.centered = false;
	_sprite.swf_film = film;
	_sprite.clip_to_stage = true;
	_sprite.audio_enabled = false;
	_viewport.add_child(_sprite);

	var controls : HBoxContainer = HBoxContainer.new();
	add_child(controls);
	_play_button = Button.new();
	_play_button.text = tr("Play");
	_play_button.toggle_mode = true;
	_play_button.toggled.connect(_toggle_playback);
	controls.add_child(_play_button);

	_slider = HSlider.new();
	_slider.min_value = 1;
	_slider.max_value = maxi(1, int(film.get(&"total_frame")));
	_slider.step = 1;
	_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	_slider.value_changed.connect(_seek);
	controls.add_child(_slider);

	_counter = Label.new();
	_counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT;
	controls.add_child(_counter);
	_sprite.swf_frame_changed.connect(_update_frame);
	_update_frame(_sprite.current_frame);
	_fit_stage();

func _fit_stage() -> void :
	if (_sprite == null) :
		return;
	var stage : Rect2 = _sprite.swf_film.get(&"stage_rect");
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
	_counter.text = "%d / %d" % [frame, int(_slider.max_value)];
