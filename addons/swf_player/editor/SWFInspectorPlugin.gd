@tool
extends EditorInspectorPlugin;

const SWFPreview = preload("SWFPreview.gd");

func _can_handle(object : Object) -> bool :
	return object is SWFFilm;

func _parse_begin(object : Object) -> void :
	if (object is SWFFilm) :
		add_custom_control(SWFPreview.new(object));
