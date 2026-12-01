@tool
@icon("./icons/flash.svg")
class_name SwfFilm extends Resource;

@export var source_path : String;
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
@export var frame_commands : Dictionary = {};
@export var symbol_classes : Dictionary[String, int] = {};
@export var exported_symbols : Dictionary[String, int] = {};
@export var imported_symbols : Array[Dictionary] = [];
@export var binary_data : Dictionary[int, PackedByteArray] = {};
@export var init_actions : Dictionary[int, PackedByteArray] = {};
@export var frame_actions : Dictionary = {};
@export var abc_tag_codes : PackedInt32Array = PackedInt32Array();
@export var abc_blocks : Array[PackedByteArray] = [];
@export var uses_avm2 : bool = false;
@export_storage var aot_format_version : int = 0;
@export var aot_shards : Array[GDScript] = [];
@export_storage var aot_shard_sources : PackedStringArray = PackedStringArray();
@export_storage var aot_class_to_shard : Dictionary = {};
@export var aot_asset_stubs : Dictionary = {};
@export var buttons : Dictionary = {};
@export var button_release_actions : Dictionary = {};
@export var scaling_grids : Dictionary[int, Rect2] = {};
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
