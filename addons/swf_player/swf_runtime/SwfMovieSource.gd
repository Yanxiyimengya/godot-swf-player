@tool
extends RefCounted;

# The source path is a logical SWF path, including when Godot remaps it in a PCK.
static func read(path : String, referring_movie : String = "") -> Variant :
	if (path.is_empty()) :
		return ERR_INVALID_PARAMETER;
	if (path.contains("://") && !path.begins_with("res://") && !path.begins_with("user://")) :
		return ERR_UNAVAILABLE;
	var source : String = path;
	if (path.is_relative_path() && !referring_movie.is_empty()) :
		source = referring_movie.get_base_dir().path_join(path).simplify_path();
	if (source.begins_with("res://") && ResourceLoader.exists(source)) :
		var imported : SwfFilm = ResourceLoader.load(source) as SwfFilm;
		if (imported != null) :
			return imported;
	var file : FileAccess = FileAccess.open(source, FileAccess.READ);
	if (file == null) :
		return FileAccess.get_open_error();
	if (file.get_length() > SwfParser.MAX_FILE_SIZE) :
		return ERR_FILE_CORRUPT;
	return decode(file.get_buffer(file.get_length()), source);

static func script_dependency_path(path : String, referring_movie : String) -> String :
	if (path.is_empty() || referring_movie.is_empty() || !path.is_relative_path()
			|| path.contains(":") || path.contains("\\") || ".." in path.split("/")) :
		return "";
	return referring_movie.get_base_dir().path_join(path).simplify_path();

static func decode(bytes : PackedByteArray, source : String = "") -> Variant :
	var result : Variant = SwfParser.parse(bytes);
	if (result is SwfFilm) :
		result.source_path = source;
	return result;
