@tool
extends EditorImportPlugin;

const BitmapAtlas = preload("swf_phaser/SwfBitmapAtlas.gd");

func _get_importer_name() -> String :
	return "ym.swf_player.plugin";

func _get_visible_name() -> String :
	return "SWF Animation";

func _get_recognized_extensions() -> PackedStringArray :
	return PackedStringArray(["swf"]);

func _get_save_extension() -> String :
	return "res";

func _get_resource_type() -> String :
	return "Resource";

func _get_format_version() -> int :
	return 10;

func _get_preset_count() -> int :
	return 1;

func _get_preset_name(_preset_index : int) -> String :
	return "Default";

func _get_import_options(_path : String, _preset_index : int) -> Array[Dictionary] :
	return [{"name": "pack_texture_atlas", "default_value": true}];

func _get_option_visibility(_path : String, _option_name : StringName, _options : Dictionary) -> bool :
	return true;

func _get_priority() -> float :
	return 1.0;

func _get_import_order() -> int :
	return ResourceImporter.IMPORT_ORDER_DEFAULT;

func _can_import_threaded() -> bool :
	# 离屏绘制需要在主线程执行
	return false;

func _import(source_file : String, save_path : String, options : Dictionary,
		_platform_variants : Array[String], _gen_files : Array[String]) -> Error :
	var file : FileAccess = FileAccess.open(source_file, FileAccess.READ);
	if (file == null) :
		return FileAccess.get_open_error();
	var result : Variant = SwfParser.parse(file.get_buffer(file.get_length()), true);
	if (!(result is SwfFilm)) :
		return result;
	if (! result.unsupported_tags.is_empty()) :
		push_warning("%s: SWF tags without complete support %s" % [source_file, result.unsupported_tags]);
	if (options.get("pack_texture_atlas", true)) :
		BitmapAtlas.pack(result);
	return ResourceSaver.save(result, save_path + "." + _get_save_extension(), ResourceSaver.FLAG_COMPRESS);
