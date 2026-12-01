@tool
extends EditorImportPlugin;

const AotCompiler = preload("swf_aot/SwfAotCompiler.gd");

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
	return 24;

func _get_preset_count() -> int :
	return 1;

func _get_preset_name(_preset_index : int) -> String :
	return "Default";

func _get_import_options(_path : String, _preset_index : int) -> Array[Dictionary] :
	return [];

func _get_option_visibility(_path : String, _option_name : StringName, _options : Dictionary) -> bool :
	return true;

func _get_priority() -> float :
	return 1.0;

func _get_import_order() -> int :
	return ResourceImporter.IMPORT_ORDER_DEFAULT;

func _can_import_threaded() -> bool :
	# 离屏绘制需要在主线程执行
	return false;

func _import(source_file : String, save_path : String, _options : Dictionary,
		_platform_variants : Array[String], _gen_files : Array[String]) -> Error :
	var file : FileAccess = FileAccess.open(source_file, FileAccess.READ);
	if (file == null) :
		return FileAccess.get_open_error();
	var result : Variant = SwfParser.parse(file.get_buffer(file.get_length()), true);
	if (!(result is SwfFilm)) :
		return result;
	if (! result.unsupported_tags.is_empty()) :
		push_warning("%s: SWF tags without complete support %s" % [source_file, result.unsupported_tags]);
	result.source_path = source_file;
	if (!result.abc_blocks.is_empty()) :
		var aot : Dictionary = AotCompiler.compile_film(result);
		if (aot.get("status", FAILED) == OK) :
			result.aot_format_version = AotCompiler.AOT_FORMAT_VERSION;
			result.aot_shards = aot.shards;
			result.aot_shard_sources = aot.get("shard_sources", PackedStringArray());
			result.aot_class_to_shard = aot.get("class_to_shard", {});
			result.aot_asset_stubs = aot.asset_stubs;
		else :
			push_warning("%s: AOT compile skipped (interpreter fallback active): %s" % [source_file, aot.get("diagnostic", "")]);
	return ResourceSaver.save(result, save_path + "." + _get_save_extension(), ResourceSaver.FLAG_COMPRESS);
