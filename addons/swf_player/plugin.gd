@tool
extends EditorPlugin;

const SWF_IMPORT_PLUGIN : GDScript = preload("swf_import_plugin.gd");
const SWF_INSPECTOR_PLUGIN : GDScript = preload("editor/SwfInspectorPlugin.gd");

var swf_import_plugin : EditorImportPlugin;
var swf_inspector_plugin : EditorInspectorPlugin;
var _scene_tree_editor : Node;

func _enter_tree() -> void :
	swf_import_plugin = SWF_IMPORT_PLUGIN.new();
	add_import_plugin(swf_import_plugin);
	swf_inspector_plugin = SWF_INSPECTOR_PLUGIN.new();
	add_inspector_plugin(swf_inspector_plugin);
	EditorInterface.get_resource_filesystem().resources_reimported.connect(_refresh_swf_previews);
	_connect_scene_tree_drop.call_deferred();

func _exit_tree() -> void :
	if (is_instance_valid(_scene_tree_editor)) :
		_scene_tree_editor.disconnect(&"files_dropped", _assign_dropped_swf);
	_scene_tree_editor = null;
	EditorInterface.get_resource_filesystem().resources_reimported.disconnect(_refresh_swf_previews);
	remove_inspector_plugin(swf_inspector_plugin);
	remove_import_plugin(swf_import_plugin);
	swf_inspector_plugin = null;
	swf_import_plugin = null;

func _connect_scene_tree_drop() -> void :
	if (!is_inside_tree()) :
		return;
	for dock : Node in EditorInterface.get_base_control().find_children("*", "SceneTreeDock", true, false) :
		for tree_editor : Node in dock.find_children("*", "SceneTreeEditor", true, false) :
			if (tree_editor.has_signal(&"files_dropped")) :
				_scene_tree_editor = tree_editor;
				_scene_tree_editor.connect(&"files_dropped", _assign_dropped_swf);
				return;

func _assign_dropped_swf(files : PackedStringArray, path : NodePath, section : int) -> void :
	if (section != 0 || files.size() != 1 || files[0].get_extension().to_lower() != "swf") :
		return;
	var sprite : Node = _scene_tree_editor.get_node_or_null(path);
	var scene : Node = EditorInterface.get_edited_scene_root();
	if (!(sprite is SwfSprite2D || sprite is SwfPlayerCanvas) || scene == null || (sprite != scene && !scene.is_ancestor_of(sprite))) :
		return;
	if (sprite != scene && sprite.owner != scene && (sprite.owner == null || !scene.is_editable_instance(sprite.owner))) :
		return;
	var film : SwfFilm = ResourceLoader.load(files[0]) as SwfFilm;
	if (film == null || sprite.swf_film == film) :
		return;
	var undo : EditorUndoRedoManager = get_undo_redo();
	undo.create_action("Set SWF Files", UndoRedo.MERGE_DISABLE, sprite);
	undo.add_do_property(sprite, &"swf_film", film);
	undo.add_undo_property(sprite, &"swf_film", sprite.swf_film);
	undo.commit_action();

func _refresh_swf_previews(paths : PackedStringArray) -> void :
	var films : Dictionary[String, SwfFilm] = {};
	for node : Node in get_tree().get_nodes_in_group(&"swf_editor_preview") :
		var sprite : SwfSprite2D = node as SwfSprite2D;
		if (sprite == null || sprite.swf_film == null) :
			continue;
		var path : String = sprite.swf_film.resource_path;
		if (!paths.has(path)) :
			continue;
		if (!films.has(path)) :
			films[path] = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE_DEEP) as SwfFilm;
			if (films[path] != null) :
				films[path].emit_changed();
		var film : SwfFilm = films[path];
		if (film != null && sprite.swf_film != film) :
			sprite.swf_film = film;
