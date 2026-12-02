@tool
extends EditorInspectorPlugin;

const Preview = preload("SwfPreview.gd");
const PREVIEW_SCENE : PackedScene = preload("SwfPreview.tscn");

func _can_handle(object : Object) -> bool :
	return object is SwfFilm;

func _parse_begin(object : Object) -> void :
	if (object is SwfFilm) :
		var preview : Preview = PREVIEW_SCENE.instantiate() as Preview;
		preview.film = object;
		add_custom_control(preview);
