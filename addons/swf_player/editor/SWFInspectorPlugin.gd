@tool
extends EditorInspectorPlugin;

const SwfPreview = preload("SwfPreview.gd");

func _can_handle(object : Object) -> bool :
	return object is SwfFilm;

func _parse_begin(object : Object) -> void :
	if (object is SwfFilm) :
		add_custom_control(SwfPreview.new(object));
