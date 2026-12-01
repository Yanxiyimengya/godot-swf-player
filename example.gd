extends Control;

const SWF_DIRECTORY : String = "res://swf/";
const DEFAULT_DEMO : String = "tween_animation.swf";
const PREVIEW_MARGIN : float = 16.0;

@onready var _preview : ColorRect = %Preview;
@onready var _sprite : SwfSprite2D = %Sprite;
@onready var _status : Label = %Status;
@onready var _assets : OptionButton = %Assets;
@onready var _playback : Button = %Playback;
@onready var _restart : Button = %Restart;
@onready var _interpolation : CheckButton = %Interpolation;

func _ready() -> void :
	_preview.resized.connect(_fit_stage);
	_assets.item_selected.connect(_select_asset);
	_playback.pressed.connect(_toggle_playback);
	_restart.pressed.connect(_restart_playback);
	_interpolation.toggled.connect(_set_interpolation);

	var entries : PackedStringArray = ResourceLoader.list_directory(SWF_DIRECTORY);
	entries.sort();
	var initial_index : int = 0;
	for entry : String in entries :
		if (entry.get_extension().to_lower() == "swf") :
			var index : int = _assets.item_count;
			var label : String = entry.get_basename().capitalize();
			_assets.add_item(label);
			_assets.set_item_metadata(index, SWF_DIRECTORY + entry);
			if (entry == DEFAULT_DEMO) :
				initial_index = index;

	_assets.disabled = _assets.item_count == 0;
	if (_assets.disabled) :
		_status.text = "swf 目录中没有已导入的 SWF";
		_update_controls();
		return;

	_assets.select(initial_index);
	_select_asset(initial_index);

func _select_asset(index : int) -> void :
	var path : String = _assets.get_item_metadata(index);
	var film : SwfFilm = ResourceLoader.load(path) as SwfFilm;
	_sprite.pause();
	_sprite.swf_film = film;
	_status.text = "无法加载 %s" % path.get_file() if film == null else "";
	_sprite.visible = film != null;
	if (film != null) :
		_fit_stage();
		_sprite.restart();
	_update_controls();

func _fit_stage() -> void :
	_sprite.position = _preview.size * 0.5;
	if (_sprite.swf_film == null) :
		return;
	var stage_size : Vector2 = _sprite.swf_film.stage_rect.size;
	if (stage_size.x <= 0.0 || stage_size.y <= 0.0) :
		return;
	var available : Vector2 = (_preview.size - Vector2.ONE * PREVIEW_MARGIN * 2.0).max(Vector2.ONE);
	var fit : float = minf(available.x / stage_size.x, available.y / stage_size.y);
	_sprite.scale = Vector2.ONE * fit;

func _toggle_playback() -> void :
	_sprite.playing = ! _sprite.playing;
	_update_controls();

func _restart_playback() -> void :
	_sprite.restart();
	_update_controls();

func _set_interpolation(enabled : bool) -> void :
	_sprite.interpolate_frames = enabled;

func _update_controls() -> void :
	_playback.disabled = _sprite.swf_film == null;
	_restart.disabled = _playback.disabled;
	_interpolation.disabled = _playback.disabled;
	_playback.text = "Stop" if _sprite.playing else "Play";
