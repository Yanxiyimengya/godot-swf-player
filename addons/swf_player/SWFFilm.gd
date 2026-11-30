@tool
@icon("./icons/flash.svg")
class_name SwfFilm extends Resource;

@export var version : int = 0;
@export var is_compression : bool = false;
@export var stage_rect : Rect2 = Rect2();
@export var frame_rate : float = 12.0;
@export var total_frame : int = 1;
@export var background_color : Color = Color.WHITE;
@export var animation_library : AnimationLibrary;
@export var images : Dictionary[int, ImageTexture] = {};
@export var shapes : Dictionary[int, Dictionary] = {};
@export var symbols : Dictionary[String, int] = {};
@export var static_symbols : Dictionary[int, Array] = {};
@export var sounds : Dictionary[int, Dictionary] = {};
@export var unsupported_tags : PackedInt32Array = PackedInt32Array();

var size : Vector2i :
	get :
		return Vector2i(ceil(stage_rect.size.x), ceil(stage_rect.size.y));

func get_clip(character_id : int = 0) -> Animation :
	if (animation_library == null) :
		return null;
	var clip_name : StringName = &"main" if character_id == 0 else StringName("sprite_%d" % character_id);
	return animation_library.get_animation(clip_name) if animation_library.has_animation(clip_name) else null;
