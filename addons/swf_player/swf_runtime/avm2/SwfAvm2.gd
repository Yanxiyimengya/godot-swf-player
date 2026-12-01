@tool
extends RefCounted;

const Abc = preload("SwfAbc.gd");
const Display = preload("SwfAvm2Display.gd");
const MovieSource = preload("../SwfMovieSource.gd");
const Reader = SwfParser.Reader;
const UNDEFINED : StringName = &"undefined";
const INSTRUCTION_LIMIT : int = 3000000;
const MAX_STORAGE : int = 16384;
const MAX_BITMAP_PIXELS : int = 16777216;
const DESCRIBE_TYPE : String = "flash.utils.describeType";
const GET_TIMER : String = "flash.utils.getTimer";
const GET_CLASS_NAME : String = "flash.utils.getQualifiedClassName";
const GET_DEFINITION : String = "flash.utils.getDefinitionByName";
const GLOBAL_FUNCTIONS : Array[String] = ["trace", DESCRIBE_TYPE, GET_TIMER, GET_CLASS_NAME, GET_DEFINITION,
	"parseFloat", "parseInt", "isNaN", "isFinite"];
const MAX_CALL_DEPTH : int = 64;
const ROOT_CLASSES : Array[String] = ["Object", "flash.events.EventDispatcher", "flash.display.DisplayObject",
	"flash.display.InteractiveObject", "flash.display.DisplayObjectContainer", "flash.display.Sprite",
	"flash.display.MovieClip", "flash.events.MouseEvent", "flash.events.Event", "flash.display.Loader",
	"flash.net.URLRequest", "__AS3__.vec.Vector", "String", "Number", "int", "uint", "Boolean", "flash.utils.Dictionary", "Array", "flash.display.Stage", "flash.display.StageAlign",
	"flash.display.StageScaleMode", "flash.events.KeyboardEvent", "flash.ui.Keyboard", "flash.display.StageQuality",
	"flash.geom.Rectangle", "flash.geom.Point", "flash.geom.Matrix", "flash.geom.ColorTransform",
	"flash.display.BitmapData", "flash.display.Bitmap", "flash.display.BitmapDataChannel", "flash.media.SoundTransform",
	"flash.net.URLLoader", "flash.net.URLLoaderDataFormat", "flash.events.IOErrorEvent",
	"flash.events.SecurityErrorEvent", "flash.events.ProgressEvent", "flash.events.HTTPStatusEvent",
	"flash.text.TextField", "flash.text.TextFormat", "flash.text.TextFieldAutoSize",
	"flash.text.TextFieldType", "flash.text.TextFormatAlign", "flash.filters.GlowFilter", "flash.filters.BlurFilter",
	"XML", "XMLList", "flash.media.Sound", "flash.media.SoundLoaderContext", "flash.media.SoundChannel", "RegExp",
	"flash.net.SharedObject", "flash.utils.ByteArray", "Math", "Function", "flash.ui.Mouse",
	"Error", "TypeError", "RangeError", "ArgumentError"];

var display : Display = Display.new();
var globals : Dictionary = {};
var diagnostic : String :
	get :
		return _diagnostic if !_diagnostic.is_empty() else "method %d, offset %d (opcode 0x%02x)" % [_last_method, _last_offset, _last_opcode];
	set(value) :
		_diagnostic = value;
var _diagnostic : String = "";
var _last_method : int = -1;
var _last_offset : int = -1;
var _last_opcode : int = 0;
var _budget : int;
var _clock_started : int;
var _virtual_ms : int = 0;
var _empty_properties : Dictionary = {};
var _root_names : Dictionary = {};
var _global_names : Dictionary = {};
var _decoded : Array[Abc] = [];
var _unit_sources : Array[String] = [];
var _pending_loads : Array[Dictionary] = [];
var _loaded_paths : Dictionary = {};
var _sound_symbols : Dictionary = {};
var _binary_symbols : Dictionary[String, PackedByteArray] = {};
var _bitmap_symbols : Dictionary[String, ImageTexture] = {};
var _audio_commands : Array[Dictionary] = [];
var _next_channel : int = 0;
var _shared_objects : Dictionary = {};
var _load_count : int = 0;
var _updates_since_collection : int = 0;
var _objects : Dictionary[int, Dictionary] = {};
var _next_object_id : int = 0;
var _bitmap_pixels : int = 0;
var _linked : Dictionary = {};
var _method_tables : Dictionary = {};
var _declarations : Dictionary[String, Vector2i] = {};
var _script_states : Dictionary[Vector2i, int] = {};
var _document : Dictionary = {};
var _stage : Dictionary = {};
var _frame_scripts : Dictionary[int, Dictionary] = {};
var _pressed_target : int = -1;
var _method_cache : Dictionary = {};
var _slot_types : Dictionary = {};
var _step_count : int = 0;

func start(film : SwfFilm, trace_output : Callable) -> Error :
	_budget = INSTRUCTION_LIMIT;
	_clock_started = Time.get_ticks_msec();
	if (_root_names.is_empty()) :
		for name : String in ROOT_CLASSES :
			_root_names[name] = true;
		for name : String in GLOBAL_FUNCTIONS :
			_global_names[name] = true;
	globals["undefined"] = UNDEFINED;
	globals["NaN"] = NAN;
	globals["Infinity"] = INF;
	var status : Error = _register_film(film, trace_output);
	if (status != OK) :
		return status;
	_document = {};
	_stage = {"stage_object": true, "properties": {"stageWidth": int(film.stage_rect.size.x),
		"stageHeight": int(film.stage_rect.size.y), "frameRate": film.frame_rate,
		"mouseX": 0.0, "mouseY": 0.0,
		"align": "", "scaleMode": "showAll"}};
	return _initialize_document(film, _document, trace_output);

func _register_film(film : SwfFilm, trace_output : Callable) -> Error :
	for name : String in film.symbol_classes :
		var id : int = film.symbol_classes[name];
		if (film.sounds.has(id) && !_sound_symbols.has(name)) :
			_sound_symbols[name] = film.sounds[id];
		if (film.binary_data.has(id) && !_binary_symbols.has(name)) :
			_binary_symbols[name] = film.binary_data[id];
		if (film.images.has(id) && !_bitmap_symbols.has(name)) :
			_bitmap_symbols[name] = film.images[id];
	var start_index : int = _decoded.size();
	var units : Array[Abc] = [];
	for index : int in range(film.abc_blocks.size()) :
		var tag : int = film.abc_tag_codes[index] if index < film.abc_tag_codes.size() else 82;
		var result : Variant = Abc.from_swf_tag(tag, film.abc_blocks[index]);
		if (result is int) :
			diagnostic = "ABC %d: %s" % [index, error_string(result)];
			return result;
		units.append(result);
	_decoded.append_array(units);
	_unit_sources.resize(_decoded.size());
	for index : int in range(start_index, _decoded.size()) :
		_unit_sources[index] = film.source_path;
	for unit : int in range(start_index, _decoded.size()) :
		var abc : Abc = _decoded[unit];
		for index : int in range(abc.scripts.size()) :
			for declaration : Dictionary in abc.scripts[index].traits :
				var name : String = abc.qualified_name(declaration.name);
				if (!name.is_empty() && !_declarations.has(name)) :
					_declarations[name] = Vector2i(unit, index);
	for unit : int in range(start_index, _decoded.size()) :
		if (_decoded[unit].lazy_init) :
			continue;
		for index : int in range(_decoded[unit].scripts.size()) :
			var error : Error = _init_script(Vector2i(unit, index), trace_output, 0);
			if (error != OK) :
				return error;
	return OK;

func _initialize_document(film : SwfFilm, document : Dictionary, trace_output : Callable) -> Error :
	for name : String in film.symbol_classes :
		if (film.symbol_classes[name] != 0) :
			continue;
		if (_declarations.has(name)) :
			var initialized : Error = _init_script(_declarations[name], trace_output, 0);
			if (initialized != OK) :
				return initialized;
		var descriptor : Variant = _read_collection_value(globals.get(name));
		if (!(descriptor is Dictionary) || !descriptor.has("class")) :
			diagnostic = "document class '%s' was not linked" % name;
			return ERR_UNAVAILABLE;
		document.instance_class = descriptor["class"];
		var error : Error = _construct(descriptor["class"], document, [], trace_output, 0);
		if (error != OK) :
			diagnostic = "document constructor '%s': %s" % [name, diagnostic];
		return error;
	return OK;

func flush_loads(trace_output : Callable) -> Error :
	var requests : Array[Dictionary] = _pending_loads;
	_pending_loads = [];
	for request : Dictionary in requests :
		var loader : Dictionary = _objects.get(request.id, {}) if request.get("url_loader", false) else display.node(request.id);
		if (loader.is_empty() || loader.get("load_version", 0) != request.version) :
			continue;
		if (request.get("url_loader", false)) :
			var url_status : Error = _finish_sound_load(loader, request, trace_output) if loader.get("sound", false) else _finish_url_load(loader, request, trace_output);
			if (url_status != OK) :
				return url_status;
			continue;
		var film : Variant = _loaded_paths.get(request.key);
		if (film == null) :
			film = MovieSource.read(request.key) if !request.key.is_empty() else ERR_UNAUTHORIZED;
			if (film is SwfFilm) :
				_loaded_paths[request.key] = film;
				_budget = INSTRUCTION_LIMIT;
				var registered : Error = _register_film(film, trace_output);
				if (registered != OK) :
					return registered;
		if (film is int) :
			var failed : Dictionary = {"type": "ioError", "text": error_string(film)};
			var listeners : Array = _listeners(loader, "ioError");
			if (listeners.is_empty()) :
				diagnostic = "Loader failed for '%s': %s" % [request.path, failed.text];
				return film;
			var status : Error = _dispatch_listeners(listeners, failed, trace_output);
			if (status != OK) :
				return status;
			continue;
		var child : Dictionary = {};
		_budget = INSTRUCTION_LIMIT;
		var prepared : Error = _initialize_document(film, child, trace_output);
		if (prepared != OK) :
			return prepared;
		if (child.has("display_id")) :
			var attached : Error = display.add_child(loader, child);
			if (attached != OK) :
				return attached;
			loader.loaded_id = child.display_id;
		var status : Error = _dispatch_listeners(_listeners(loader, "complete"), {"type": "complete"}, trace_output,
			{"loader_info_id": loader.display_id});
		if (status != OK) :
			return status;
	return OK;

func _finish_sound_load(sound : Dictionary, request : Dictionary, trace_output : Callable) -> Error :
	var error : Error = ERR_UNAUTHORIZED;
	var stream : AudioStreamMP3;
	if (!request.key.is_empty()) :
		var file : FileAccess = FileAccess.open(request.key, FileAccess.READ);
		if (file == null) :
			error = FileAccess.get_open_error();
		elif (file.get_length() > SwfParser.MAX_FILE_SIZE) :
			error = ERR_OUT_OF_MEMORY;
		else :
			stream = AudioStreamMP3.load_from_buffer(file.get_buffer(file.get_length()));
			error = OK if stream != null else ERR_FILE_UNRECOGNIZED;
	if (error != OK) :
		var listeners : Array = _listeners(sound, "ioError");
		if (listeners.is_empty()) :
			diagnostic = "Sound failed for '%s': %s" % [request.path, error_string(error)];
			return error;
		return _dispatch_listeners(listeners, {"type": "ioError", "text": error_string(error)}, trace_output);
	sound.sound_data = {"stream": stream, "length": stream.get_length(), "delay": 0.0};
	return _dispatch_listeners(_listeners(sound, "complete"), {"type": "complete"}, trace_output);

func take_audio_commands() -> Array[Dictionary] :
	var commands : Array[Dictionary] = _audio_commands;
	_audio_commands = [];
	return commands;

func _get_shared_object(source : String, name : String) -> Dictionary :
	var key : String = (source + "\n" + name).sha256_text();
	if (_shared_objects.has(key)) :
		return _objects.get(_shared_objects[key], {});
	var path : String = "user://swf_shared_objects/" + key + ".json";
	var data : Dictionary = {};
	if (FileAccess.file_exists(path)) :
		var file : FileAccess = FileAccess.open(path, FileAccess.READ);
		if (file != null && file.get_length() <= 1048576) :
			var decoded : Variant = JSON.parse_string(file.get_as_text());
			if (decoded is Dictionary) :
				data = decoded;
	var value : Dictionary = {"shared_path": path, "properties": {}};
	var record : int = _object_handle(value);
	if (record < 0) :
		return {};
	value.properties.data = _property_value(_from_shared_json(data, 0));
	_shared_objects[key] = record;
	return value;

func _flush_shared_object(value : Dictionary) -> Error :
	var data : Variant = _read_collection_value(_properties(value).data);
	if (!(data is Dictionary)) :
		return ERR_INVALID_DATA;
	var payload : String = JSON.stringify(_serialize_shared(data, 0));
	if (payload.to_utf8_buffer().size() > 1048576) :
		return ERR_OUT_OF_MEMORY;
	var status : Error = DirAccess.make_dir_recursive_absolute("user://swf_shared_objects");
	if (status != OK) :
		return status;
	var file : FileAccess = FileAccess.open(value.shared_path, FileAccess.WRITE);
	if (file == null) :
		return FileAccess.get_open_error();
	file.store_string(payload);
	return file.get_error();

func _serialize_shared(value : Variant, depth : int) -> Variant :
	if (depth >= 16) :
		return null;
	if (!(value is Dictionary)) :
		return null if value is StringName else value;
	if (value.has("vector_elements")) :
		var elements : Array = [];
		for item : Variant in value.vector_elements :
			elements.append(_serialize_shared(_read_collection_value(item), depth + 1));
		return elements;
	var result : Dictionary = {};
	for field : Variant in _properties(value) :
		result[str(field)] = _serialize_shared(_read_collection_value(_properties(value)[field]), depth + 1);
	return result;

func _from_shared_json(value : Variant, depth : int) -> Variant :
	if (depth >= 16) :
		return null;
	if (value is Array) :
		var elements : Array = [];
		for item : Variant in value :
			elements.append(_property_value(_from_shared_json(item, depth + 1)));
		return _array_value(elements);
	if (value is Dictionary) :
		var fields : Dictionary = {};
		for field : String in value :
			fields[field] = _property_value(_from_shared_json(value[field], depth + 1));
		return {"plain_object": true, "properties": fields};
	return value;

func _byte_array_method(target : Dictionary, name : String, args : Array) -> Dictionary :
	var fields : Dictionary = target.properties;
	var position : int = _int32(_number(fields.position));
	var bytes : PackedByteArray = target.byte_array;
	if (position < 0 || position > SwfParser.MAX_FILE_SIZE) :
		return {"status": ERR_PARAMETER_RANGE_ERROR};
	if (name == "readUTFBytes" && args.size() == 1) :
		var count : int = _int32(_number(args[0]));
		if (count < 0 || count > bytes.size() - position) :
			return {"status": ERR_FILE_EOF};
		fields.position = position + count;
		return {"status": OK, "value": _decode_flash_utf8(bytes.slice(position, position + count))};
	if (name == "writeObject" && args.size() == 1 && fields.objectEncoding == 3) :
		var encoded : PackedByteArray = _write_amf(args[0], 0);
		if (encoded.is_empty() || encoded.size() > SwfParser.MAX_FILE_SIZE - position) :
			return {"status": ERR_UNAVAILABLE};
		if (position + encoded.size() > bytes.size()) :
			bytes.resize(position + encoded.size());
		for index : int in range(encoded.size()) :
			bytes[position + index] = encoded[index];
		target.byte_array = bytes;
		fields.position = position + encoded.size();
		fields.length = bytes.size();
		return {"status": OK};
	if (name == "readObject" && args.is_empty() && fields.objectEncoding == 3) :
		var reader = Reader.new(bytes);
		reader.pos = position;
		var value : Variant = _read_amf(reader, 0);
		if (reader.failed) :
			return {"status": ERR_FILE_CORRUPT};
		fields.position = reader.pos;
		return {"status": OK, "value": value};
	return {"status": ERR_UNAVAILABLE};

func _decode_flash_utf8(bytes : PackedByteArray) -> String :
	var index : int = 3 if bytes.size() >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf else 0;
	var code_points : PackedInt32Array = [];
	while index < bytes.size() :
		var first : int = bytes[index];
		index += 1;
		if (first == 0) :
			break;
		var count : int = 0;
		var prefix : int = first;
		while (prefix & 0x80) :
			prefix = (prefix << 1) & 0xff;
			count += 1;
		var point : int = first;
		if (count >= 2 && index + mini(count - 1, 3) <= bytes.size()) :
			var length : int = mini(count - 1, 3);
			var decoded : int = first & (255 >> count);
			var valid : bool = true;
			for byte_index : int in range(index, index + length) :
				var byte : int = bytes[byte_index];
				if ((byte & 0xc0) != 0x80) :
					valid = false;
					break;
				decoded = (decoded << 6) | (byte & 63);
			if (valid && decoded >= 0x80 && decoded <= 0x10ffff && !(decoded >= 0xd800 && decoded <= 0xdfff)) :
				point = decoded;
				index += length;
		code_points.append(point);
	return code_points.to_byte_array().get_string_from_utf32();

func _amf_uint(value : int) -> PackedByteArray :
	var result : PackedByteArray = [];
	if (value >= 0x200000) :
		result.append(0x80 | ((value >> 22) & 0x7f));
		result.append(0x80 | ((value >> 15) & 0x7f));
		result.append(0x80 | ((value >> 8) & 0x7f));
		result.append(value & 0xff);
	else :
		if (value >= 0x4000) :
			result.append(0x80 | ((value >> 14) & 0x7f));
		if (value >= 0x80) :
			result.append(0x80 | ((value >> 7) & 0x7f));
		result.append(value & 0x7f);
	return result;

func _amf_string(value : String) -> PackedByteArray :
	var bytes : PackedByteArray = value.to_utf8_buffer();
	return _amf_uint(bytes.size() * 2 + 1) + bytes;

func _write_amf(value : Variant, depth : int) -> PackedByteArray :
	if (depth >= 32) :
		return PackedByteArray();
	if (value is StringName && value == UNDEFINED) :
		return PackedByteArray([0]);
	if (value == null) :
		return PackedByteArray([1]);
	if (value is bool) :
		return PackedByteArray([3 if value else 2]);
	if (value is int && value >= -0x10000000 && value <= 0x0fffffff) :
		return PackedByteArray([4]) + _amf_uint(value & 0x1fffffff);
	if (value is int || value is float) :
		var number : PackedByteArray = [];
		number.resize(8);
		number.encode_double(0, float(value));
		number.reverse();
		return PackedByteArray([5]) + number;
	if (value is String) :
		return PackedByteArray([6]) + _amf_string(value);
	if (value is Dictionary && value.has("vector_elements")) :
		var items : Array = value.vector_elements;
		var result : PackedByteArray = PackedByteArray([9]) + _amf_uint(items.size() * 2 + 1) + PackedByteArray([1]);
		for item : Variant in items :
			var payload : PackedByteArray = _write_amf(_read_collection_value(item), depth + 1);
			if (payload.is_empty()) :
				return payload;
			result.append_array(payload);
		return result;
	if (value is Dictionary && value.get("plain_object", false)) :
		var result : PackedByteArray = [10, 11, 1];
		for key : String in _properties(value) :
			if (key.is_empty()) :
				return PackedByteArray();
			var payload : PackedByteArray = _write_amf(_read_collection_value(_properties(value)[key]), depth + 1);
			if (payload.is_empty()) :
				return payload;
			result.append_array(_amf_string(key));
			result.append_array(payload);
		result.append(1);
		return result;
	return PackedByteArray();

func _read_amf_uint(reader : Reader) -> int :
	var value : int = 0;
	for index : int in range(3) :
		var byte : int = reader.u8();
		value = (value << 7) | (byte & 0x7f);
		if (byte < 0x80) :
			return value;
	return (value << 8) | reader.u8();

func _read_amf_string(reader : Reader) -> String :
	var header : int = _read_amf_uint(reader);
	if ((header & 1) == 0) :
		reader.failed = true;
		return "";
	return reader.bytes(header >> 1).get_string_from_utf8();

func _read_amf(reader : Reader, depth : int) -> Variant :
	if (depth >= 32 || reader.remaining() < 1) :
		reader.failed = true;
		return UNDEFINED;
	match reader.u8() :
		0: return UNDEFINED;
		1: return null;
		2: return false;
		3: return true;
		4:
			var value : int = _read_amf_uint(reader);
			return value - 0x20000000 if value >= 0x10000000 else value;
		5:
			var bytes : PackedByteArray = reader.bytes(8);
			if (!reader.failed) :
				bytes.reverse();
				return bytes.decode_double(0);
		6: return _read_amf_string(reader);
		9:
			var length : int = _read_amf_uint(reader);
			if (!(length & 1) || length >> 1 > MAX_STORAGE || !_read_amf_string(reader).is_empty()) :
				reader.failed = true;
				return UNDEFINED;
			var items : Array = [];
			for index : int in range(length >> 1) :
				items.append(_collection_value(_read_amf(reader, depth + 1)));
				if (reader.failed) :
					break;
			return _array_value(items);
		10:
			if (_read_amf_uint(reader) != 11 || !_read_amf_string(reader).is_empty()) :
				reader.failed = true;
				return UNDEFINED;
			var fields : Dictionary = {};
			while !reader.failed && fields.size() < MAX_STORAGE :
				var key : String = _read_amf_string(reader);
				if (key.is_empty()) :
					return {"plain_object": true, "properties": fields};
				fields[key] = _property_value(_read_amf(reader, depth + 1));
	reader.failed = true;
	return UNDEFINED;

func _finish_url_load(loader : Dictionary, request : Dictionary, trace_output : Callable) -> Error :
	var failure : Error = ERR_UNAUTHORIZED;
	var content : Variant;
	if (!request.key.is_empty()) :
		var file : FileAccess = FileAccess.open(request.key, FileAccess.READ);
		if (file == null) :
			failure = FileAccess.get_open_error();
		elif (file.get_length() > SwfParser.MAX_FILE_SIZE) :
			failure = ERR_OUT_OF_MEMORY;
		else :
			var bytes : PackedByteArray = file.get_buffer(file.get_length());
			match _properties(loader).get("dataFormat", "text") :
				"text" :
					content = _decode_flash_utf8(bytes);
					failure = OK;
				"binary" :
					content = {"byte_array": bytes, "properties": {"position": 0, "length": bytes.size()}};
					failure = OK;
				_ :
					failure = ERR_UNAVAILABLE;
	if (failure != OK) :
		var listeners : Array = _listeners(loader, "ioError");
		if (listeners.is_empty()) :
			diagnostic = "URLLoader failed for '%s': %s" % [request.path, error_string(failure)];
			return failure;
		return _dispatch_listeners(listeners, {"type": "ioError", "text": error_string(failure)}, trace_output);
	var stored : Variant = _property_value(content);
	if (content is Dictionary && !(stored is Dictionary)) :
		return ERR_OUT_OF_MEMORY;
	_properties(loader).data = stored;
	return _dispatch_listeners(_listeners(loader, "complete"), {"type": "complete"}, trace_output, loader);

func _queue_load(loader : Dictionary, path : String, source : String) -> Error :
	if (_load_count >= 128 || _pending_loads.size() >= 16) :
		return ERR_OUT_OF_MEMORY;
	_load_count += 1;
	var url_loader : bool = loader.get("url_loader", false) || loader.get("sound", false);
	var id : int = _object_handle(loader) if url_loader else loader.display_id;
	if (id < 0) :
		return ERR_OUT_OF_MEMORY;
	_unload(loader);
	_pending_loads.append({"id": id, "version": loader.load_version, "url_loader": url_loader,
		"path": path, "key": MovieSource.script_dependency_path(path, source)});
	return OK;

func _unload(loader : Dictionary) -> void :
	loader.load_version = loader.get("load_version", 0) + 1;
	if (loader.has("loaded_id")) :
		display.remove_child(loader, loader.loaded_id);
		loader.erase("loaded_id");

func _listeners(owner : Dictionary, event : String) -> Array :
	var listeners : Variant = owner.get("listeners");
	if (!(listeners is Dictionary)) :
		return _empty_listeners;
	var list : Variant = (listeners as Dictionary).get(event);
	return list if (list is Array) else _empty_listeners;

func _dispatch_listeners(listeners : Array, event : Dictionary, trace_output : Callable, target : Dictionary = {}) -> Error :
	if (!target.is_empty()) :
		event.target = _property_value(target);
		event.currentTarget = event.target;
	_budget = INSTRUCTION_LIMIT;
	for listener : Dictionary in listeners.duplicate() :
		var receiver : Dictionary = _objects.get(listener.receiver_object, {}) if listener.has("receiver_object") else display.node(listener.get("receiver", -1));
		if (receiver.is_empty()) :
			receiver = _document;
		var method : Dictionary = _decoded[listener.unit].methods[listener.method];
		var args : Array = [event] if !method.parameters.is_empty() else [];
		var result : Error = _execute(listener.unit, listener.method, trace_output, receiver,
			listener.get("owner", receiver.get("instance_class", {})), args);
		if (result != OK) :
			return result;
	return OK;

func run_frame(frame : int, trace_output : Callable) -> Error :
	# Scripts pace themselves with getTimer; a frame-driven clock keeps a slow
	# interpreter from entering an unbounded catch-up loop.
	_virtual_ms += 33;
	var status : Error = _broadcast_frame("enterFrame", trace_output);
	if (status != OK || !_frame_scripts.has(frame)) :
		return _broadcast_frame("exitFrame", trace_output) if status == OK else status;
	var callback : Dictionary = _frame_scripts[frame];
	_budget = INSTRUCTION_LIMIT;
	status = _execute(callback.unit, callback.method, trace_output, _document, callback.get("owner", _document.instance_class));
	return _broadcast_frame("exitFrame", trace_output) if status == OK else status;

var _empty_listeners : Array = [];
var _frame_targets : Dictionary = {};

func _broadcast_frame(type : String, trace_output : Callable) -> Error :
	var status : Error = _dispatch_listeners(_listeners(_stage, type), {"type": type}, trace_output, _stage);
	if (status != OK) :
		return status;
	if (_frame_targets.is_empty()) :
		return OK;
	var stale : Array = [];
	for id : int in _frame_targets :
		var object : Dictionary = display.node(id);
		if (object.is_empty()) :
			stale.append(id);
			continue;
		var listeners : Array = _listeners(object, type);
		if (listeners.is_empty()) :
			continue;
		status = _dispatch_listeners(listeners, {"type": type}, trace_output, object);
		if (status != OK) :
			break;
	for id : Variant in stale :
		_frame_targets.erase(id);
	return status;

func key(code : int, character : int, pressed : bool, shift : bool, control : bool,
		alt : bool, trace_output : Callable) -> Error :
	var event_type : String = "keyDown" if pressed else "keyUp";
	var event : Dictionary = {"type": event_type, "keyCode": code, "charCode": character,
		"shiftKey": shift, "ctrlKey": control, "altKey": alt};
	return _dispatch_listeners(_listeners(_stage, event_type), event, trace_output);

func clear_pointer() -> void :
	_pressed_target = -1;

func pointer(point : Vector2, pressed : int, trace_output : Callable) -> Error :
	if (!point.is_finite()) :
		if (pressed >= 0) :
			_pressed_target = -1;
		return OK;
	_properties(_stage)["mouseX"] = point.x;
	_properties(_stage)["mouseY"] = point.y;
	var hit : int = display.hit(_document, point);
	if (hit < 0) :
		hit = _document.get("display_id", -1);
	var event_type : String = "mouseMove" if pressed < 0 else ("mouseDown" if pressed == 1 else "mouseUp");
	var status : Error = _dispatch_mouse(hit, event_type, point, pressed == 1 || (pressed < 0 && _pressed_target >= 0), trace_output);
	if (status != OK) :
		return status;
	if (pressed == 1) :
		_pressed_target = hit;
	elif (pressed == 0) :
		var clicked : bool = hit >= 0 && hit == _pressed_target;
		_pressed_target = -1;
		if (clicked) :
			return _dispatch_mouse(hit, "click", point, false, trace_output);
	return OK;

func _dispatch_mouse(target : int, type : String, point : Vector2, down : bool, trace_output : Callable) -> Error :
	var event : Dictionary = {"type": type, "stageX": point.x, "stageY": point.y, "buttonDown": down};
	var object_target : Dictionary = display.node(target) if target >= 0 else _stage;
	while target >= 0 :
		var object : Dictionary = display.node(target);
		var result : Error = _dispatch_listeners(_listeners(object, type), event, trace_output, object_target);
		if (result != OK) :
			return result;
		target = object.parent_id;
	return _dispatch_listeners(_listeners(_stage, type), event, trace_output, object_target);

func _on_stage(object : Dictionary) -> bool :
	for depth : int in range(Display.MAX_DEPTH) :
		if (is_same(object, _document)) :
			return true;
		object = display.node(object.get("parent_id", -1));
		if (object.is_empty()) :
			break;
	return false;

func _instance_method(receiver : Dictionary, name : String, search_from : Variant = null, kind : int = 1) -> Dictionary :
	var on_class : bool = receiver.has("class") && search_from == null;
	if (search_from == null) :
		var start : Dictionary = receiver.get("class" if on_class else "instance_class", {});
		if (start.has("unit")) :
			var bucket : Dictionary = _method_cache.get(Vector3i(start.unit, start.index, kind + int(on_class) * 8), {});
			if (bucket.has(name)) :
				return bucket[name];
	var resolved : Dictionary = _resolve_instance_method(receiver, name, search_from, kind, on_class);
	if (search_from == null) :
		var start : Dictionary = receiver.get("class" if on_class else "instance_class", {});
		if (start.has("unit")) :
			var slot := Vector3i(start.unit, start.index, kind + int(on_class) * 8);
			if (!_method_cache.has(slot)) :
				_method_cache[slot] = {};
			_method_cache[slot][name] = resolved;
	return resolved;

func _resolve_instance_method(receiver : Dictionary, name : String, search_from : Variant, kind : int, on_class : bool) -> Dictionary :
	var descriptor : Dictionary = receiver.get("class" if on_class else "instance_class", {}) if search_from == null else search_from;
	var implementation_name : String = name;
	var last_dot : int = name.rfind(".");
	if (!on_class && last_dot >= 0) :
		var qualifier : String = name.substr(0, last_dot);
		if (qualifier.contains(":") && _matches_type(receiver, qualifier.replace(":", "."))) :
			implementation_name = name.substr(last_dot + 1);
	for depth : int in range(MAX_CALL_DEPTH) :
		if (descriptor.is_empty() || descriptor.has("builtin")) :
			break;
		var unit : int = descriptor.unit;
		var table : Dictionary = _method_table(unit, descriptor.index, on_class);
		var methods : Dictionary = table.get(kind, {});
		var method : int = methods.get(name, methods.get(implementation_name, -1));
		if (method >= 0) :
			var callback : Dictionary = {"unit": unit, "method": method, "owner": descriptor};
			if (receiver.has("display_id")) :
				callback.receiver = receiver.display_id;
			else :
				callback.receiver_object = _object_handle(receiver);
			return callback;
		descriptor = descriptor.base;
	return {};

func _method_table(unit : int, index : int, on_class : bool) -> Dictionary :
	var key := Vector3i(unit, index, int(on_class));
	if (!_method_tables.has(key)) :
		var abc : Abc = _decoded[unit];
		var declarations : Array = abc.classes[index].traits if on_class else abc.instances[index].traits;
		var table : Dictionary = {1: {}, 2: {}, 3: {}};
		for declaration : Dictionary in declarations :
			if (table.has(declaration.kind)) :
				table[declaration.kind][abc.qualified_name(declaration.name)] = declaration.value;
		_method_tables[key] = table;
	return _method_tables[key];

func _init_script(key : Vector2i, trace_output : Callable, depth : int) -> Error :
	if (_script_states.has(key)) :
		return OK;
	_script_states[key] = 1;
	var script : Dictionary = _decoded[key.x].scripts[key.y];
	var error : Error = _execute(key.x, script.init, trace_output, globals, {}, [], depth);
	if (error != OK) :
		diagnostic = "ABC %d, %s" % [key.x, diagnostic];
		return error;
	_script_states[key] = 2;
	return OK;

func _slot_type(object : Dictionary, name : String) -> String :
	var descriptor : Dictionary = object.get("instance_class", {});
	if (!descriptor.has("unit")) :
		return "";
	var key := Vector2i(descriptor.unit, descriptor.index);
	if (!_slot_types.has(key)) :
		var abc : Abc = _decoded[descriptor.unit];
		var table : Dictionary = {};
		for declaration : Dictionary in abc.instances[descriptor.index].traits :
			if (declaration.kind != 0 && declaration.kind != 6) :
				continue;
			var type_name : String = abc.qualified_name(declaration.value);
			table[abc.local_name(declaration.name)] = type_name;
			table[abc.qualified_name(declaration.name)] = type_name;
		_slot_types[key] = table;
	return _slot_types[key].get(name, "");

func _select_name(abc : Abc, index : int, scope : Array[Dictionary]) -> String :
	var candidates : PackedStringArray = abc.lookup_names(index);
	if (candidates.size() <= 1) :
		# A single candidate cannot be disambiguated by the scope, so the
		# lookup always resolves to it.
		return candidates[0] if !candidates.is_empty() else "";
	for name : String in candidates :
		for owner : Dictionary in scope :
			if (owner.get("properties", _empty_properties).has(name)) :
				return name;
		if (globals.has(name) || _declarations.has(name) || _root_names.has(name) || _global_names.has(name)) :
			return name;
	return candidates[0];

func render_commands() -> Array[Dictionary] :
	return _resolve_render_commands(display.rectangles(_document));

func _resolve_render_commands(commands : Array[Dictionary]) -> Array[Dictionary] :
	var result : Array[Dictionary] = [];
	for command : Dictionary in commands :
		if (command.has("children")) :
			command.children = _resolve_render_commands(command.children);
		if (command.has("bitmap_ref")) :
			var bitmap : Dictionary = _objects.get(command.bitmap_ref, {});
			var image : Image = bitmap.get("image");
			if (image == null) :
				continue;
			var texture : ImageTexture = bitmap.get("texture");
			if (texture == null) :
				texture = ImageTexture.create_from_image(image);
				bitmap.texture = texture;
			elif (bitmap.get("pixels_dirty", false) && !bitmap.get("locked", false)) :
				texture.update(image);
			if (!bitmap.get("locked", false)) :
				bitmap.pixels_dirty = false;
			command.texture = texture;
			command.rect = Rect2(command.position, Vector2(image.get_size()));
		result.append(command);
	return result;

func _render_filter(filter : Dictionary) -> Dictionary :
	var fields : Dictionary = _properties(filter);
	var result : Dictionary = {"type": filter.filter_type, "blur": Vector2(
		clampf(_number(fields.blurX), 0, 255), clampf(_number(fields.blurY), 0, 255)),
		"passes": clampi(int(_number(fields.quality)), 1, 3), "composite": true, "on_top": false,
		"inner": false, "knockout": false};
	if (filter.filter_type == 2) :
		var color : Color = Color.hex(((_int32(_number(fields.color)) & 0xffffff) << 8) | 255);
		color.a = clampf(_number(fields.alpha), 0, 1);
		result.color = color;
		result.strength = clampf(_number(fields.strength), 0, 255);
		result.inner = _truthy(fields.inner);
		result.knockout = _truthy(fields.knockout);
	return result;

func _apply_text_format(target : Dictionary, format : Dictionary) -> void :
	var fields : Dictionary = _properties(format);
	for name : String in ["size", "align"] :
		if (fields.get(name) != null) :
			target.properties[name] = fields[name];
	if (fields.get("color") != null) :
		target.properties.textColor = fields.color;
	display.revision += 1;

func _matrix_transform(object : Dictionary) -> Transform2D :
	var values : Dictionary = _properties(object);
	return Transform2D(Vector2(values.a, values.b), Vector2(values.c, values.d), Vector2(values.tx, values.ty));

func _matrix_method(object : Dictionary, name : String, arguments : Array) -> Dictionary :
	var transform : Transform2D = _matrix_transform(object);
	match name :
		"translate", "scale" :
			if (arguments.size() != 2) :
				return {"status": ERR_INVALID_PARAMETER};
			var amount := Vector2(_number(arguments[0]), _number(arguments[1]));
			if (name == "translate") :
				transform.origin += amount;
			else :
				transform = transform.scaled(amount);
		"rotate" :
			if (arguments.size() != 1) :
				return {"status": ERR_INVALID_PARAMETER};
			transform = transform.rotated(_number(arguments[0]));
		"concat" :
			if (arguments.size() != 1 || !(arguments[0] is Dictionary) || !arguments[0].get("matrix_object", false)) :
				return {"status": ERR_INVALID_PARAMETER};
			transform = _matrix_transform(arguments[0]) * transform;
		"identity" :
			transform = Transform2D.IDENTITY;
		"invert" :
			if (is_zero_approx(transform.determinant())) :
				return {"status": ERR_INVALID_DATA};
			transform = transform.affine_inverse();
		"clone" :
			return {"status": OK, "value": {"matrix_object": true, "instance_class": {"builtin": "flash.geom.Matrix"},
				"properties": _properties(object).duplicate()}};
		"transformPoint", "deltaTransformPoint" :
			if (arguments.size() != 1 || !(arguments[0] is Dictionary)) :
				return {"status": ERR_INVALID_PARAMETER};
			var point : Dictionary = _properties(arguments[0]);
			var result := Vector2(_number(point.get("x")), _number(point.get("y")));
			result = transform * result if name == "transformPoint" else transform.basis_xform(result);
			return {"status": OK, "value": {"instance_class": {"builtin": "flash.geom.Point"},
				"properties": {"x": result.x, "y": result.y}}};
		_ :
			return {};
	object.properties = {"a": transform.x.x, "b": transform.x.y, "c": transform.y.x, "d": transform.y.y,
		"tx": transform.origin.x, "ty": transform.origin.y};
	return {"status": OK};

func _rectangle_value(object : Dictionary) -> Rect2 :
	var fields : Dictionary = _properties(object);
	return Rect2(_number(fields.get("x")), _number(fields.get("y")),
		_number(fields.get("width")), _number(fields.get("height")));

func _rectangle_object(rect : Rect2) -> Dictionary :
	return {"rectangle_object": true, "instance_class": {"builtin": "flash.geom.Rectangle"},
		"properties": {"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y}};

func _rectangle_method(object : Dictionary, name : String, args : Array) -> Dictionary :
	var current : Rect2 = _rectangle_value(object);
	var value : Variant = UNDEFINED;
	match name :
		"clone": value = _rectangle_object(current);
		"isEmpty": value = !current.has_area();
		"setEmpty": object.properties = _rectangle_object(Rect2()).properties;
		"intersects", "intersection", "union", "containsRect", "equals" :
			if (args.size() != 1 || !(args[0] is Dictionary) || !args[0].get("rectangle_object", false)) :
				return {"status": ERR_INVALID_PARAMETER};
			var other : Rect2 = _rectangle_value(args[0]);
			match name :
				"intersects": value = current.intersects(other);
				"intersection": value = _rectangle_object(current.intersection(other));
				"union": value = _rectangle_object(current.merge(other));
				"containsRect": value = current.encloses(other);
				"equals": value = current == other;
		"contains", "offset", "inflate" :
			if (args.size() != 2) :
				return {"status": ERR_INVALID_PARAMETER};
			var amount := Vector2(_number(args[0]), _number(args[1]));
			if (name == "contains") :
				value = current.has_point(amount);
			else :
				if (name == "offset") :
					current.position += amount;
				else :
					current.position -= amount;
					current.size += amount * 2.0;
				object.properties = _rectangle_object(current).properties;
		"containsPoint" :
			if (args.size() != 1 || !(args[0] is Dictionary)) :
				return {"status": ERR_INVALID_PARAMETER};
			var point : Dictionary = _properties(args[0]);
			value = current.has_point(Vector2(_number(point.get("x")), _number(point.get("y"))));
		_ : return {};
	return {"status": OK, "value": value};

func _bitmap_data(receiver : Dictionary, arguments : Array) -> Error :
	var symbol : ImageTexture = _bitmap_symbols.get(_class_name(receiver));
	if (symbol != null) :
		var decoded : Image = symbol.get_image();
		if (decoded != null && !decoded.is_empty()) :
			if (decoded.get_width() * decoded.get_height() > MAX_BITMAP_PIXELS - _bitmap_pixels || _object_handle(receiver) < 0) :
				return ERR_OUT_OF_MEMORY;
			var copy : Image = decoded.duplicate();
			copy.convert(Image.FORMAT_RGBA8);
			receiver.image = copy;
			receiver.bitmap_data = true;
			receiver.transparent = true;
			_bitmap_pixels += copy.get_width() * copy.get_height();
			return OK;
	if (arguments.size() < 2 || arguments.size() > 4) :
		return ERR_INVALID_PARAMETER;
	var width : int = _int32(_number(arguments[0]));
	var height : int = _int32(_number(arguments[1]));
	if (mini(width, height) < 1 || maxi(width, height) > 8192) :
		diagnostic += " BitmapData size %d × %d" % [width, height];
		return ERR_INVALID_PARAMETER;
	if (width * height > MAX_BITMAP_PIXELS - _bitmap_pixels) :
		diagnostic += " BitmapData allocation exceeds the pixel budget";
		return ERR_OUT_OF_MEMORY;
	if (_object_handle(receiver) < 0) :
		return ERR_OUT_OF_MEMORY;
	var transparent : bool = _truthy(arguments[2]) if arguments.size() > 2 else true;
	var fill : int = _int32(_number(arguments[3])) & 0xffffffff if arguments.size() > 3 else 0xffffffff;
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8);
	if (image == null || image.is_empty()) :
		return ERR_OUT_OF_MEMORY;
	image.fill(_pixel_color(fill, transparent));
	receiver.image = image;
	receiver.bitmap_data = true;
	receiver.transparent = transparent;
	_bitmap_pixels += width * height;
	return OK;

func _bitmap_method(bitmap : Dictionary, name : String, args : Array) -> Dictionary :
	var image : Image = bitmap.get("image");
	if (image == null) :
		return {"status": ERR_INVALID_DATA};
	match name :
		"draw", "drawWithQuality" :
			return {"status": _draw_bitmap(bitmap, image, args)};
		"lock" :
			if (!args.is_empty()) :
				return {"status": ERR_INVALID_PARAMETER};
			bitmap.locked = true;
		"unlock" :
			if (args.size() > 1) :
				return {"status": ERR_INVALID_PARAMETER};
			bitmap.locked = false;
			if (bitmap.get("pixels_dirty", false)) :
				display.revision += 1;
		"dispose" :
			_release_bitmap(bitmap);
			display.revision += 1;
		"fillRect" :
			if (args.size() != 2 || !(args[0] is Dictionary)) :
				return {"status": ERR_INVALID_PARAMETER};
			var bounds : Dictionary = _properties(args[0]);
			var region := Rect2i(int(bounds.get("x", 0)), int(bounds.get("y", 0)),
				int(bounds.get("width", 0)), int(bounds.get("height", 0)));
			region = region.intersection(Rect2i(Vector2i.ZERO, image.get_size()));
			if (region.has_area()) :
				image.fill_rect(region, _pixel_color(_int32(_number(args[1])) & 0xffffffff, bitmap.transparent));
				bitmap.pixels_dirty = true;
				display.revision += 1;
		"copyPixels" :
			if (args.size() < 3 || args.size() > 6 || !(args[0] is Dictionary)
					|| !(args[1] is Dictionary) || !(args[2] is Dictionary)) :
				return {"status": ERR_INVALID_PARAMETER};
			var source : Image = args[0].get("image");
			if (source == null) :
				return {"status": ERR_INVALID_DATA};
			var fields : Dictionary = _properties(args[1]);
			var source_rect := Rect2i(int(fields.get("x", 0)), int(fields.get("y", 0)),
				int(fields.get("width", 0)), int(fields.get("height", 0)));
			var point : Dictionary = _properties(args[2]);
			var destination := Vector2i(int(point.get("x", 0)), int(point.get("y", 0)));
			var clipped : Rect2i = source_rect.intersection(Rect2i(Vector2i.ZERO, source.get_size()));
			destination += clipped.position - source_rect.position;
			var target_rect := Rect2i(destination, clipped.size);
			var target_clip := target_rect.intersection(Rect2i(Vector2i.ZERO, image.get_size()));
			if (!target_clip.has_area()) :
				return {"status": OK};
			clipped.position += target_clip.position - target_rect.position;
			clipped.size = target_clip.size;
			var merge_alpha : bool = args.size() >= 6 && _truthy(args[5]);
			if (args.size() >= 4 && args[3] != null) :
				if (!(args[3] is Dictionary) || !(args[3].get("image") is Image)) :
					return {"status": ERR_INVALID_PARAMETER};
				var alpha : Image = args[3].image;
				var alpha_point : Dictionary = _properties(args[4]) if args.size() >= 5 && args[4] is Dictionary else {};
				var mask_start := Vector2i(int(alpha_point.get("x", 0)), int(alpha_point.get("y", 0)));
				mask_start += clipped.position - source_rect.position;
				var masked : Image = source.get_region(clipped);
				for y : int in range(clipped.size.y) :
					for x : int in range(clipped.size.x) :
						var local := Vector2i(x, y);
						var mask_pixel : Vector2i = mask_start + local;
						var color : Color = masked.get_pixelv(local);
						color.a *= alpha.get_pixelv(mask_pixel).a if Rect2i(Vector2i.ZERO, alpha.get_size()).has_point(mask_pixel) else 0.0;
						masked.set_pixelv(local, color);
				source = masked;
				clipped.position = Vector2i.ZERO;
			elif (source == image) :
				source = source.get_region(clipped);
				clipped.position = Vector2i.ZERO;
			if (merge_alpha) :
				image.blend_rect(source, clipped, target_clip.position);
			else :
				image.blit_rect(source, clipped, target_clip.position);
			var source_has_alpha : bool = args[0].get("transparent", true) || (args.size() >= 4 && args[3] != null);
			if (!bitmap.transparent && !merge_alpha && source_has_alpha) :
				var pixels : PackedByteArray = image.get_data();
				var stride : int = image.get_width() * 4;
				for y : int in range(target_clip.position.y, target_clip.end.y) :
					var row : int = y * stride;
					for x : int in range(target_clip.position.x, target_clip.end.x) :
						pixels[row + x * 4 + 3] = 255;
				image.set_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, pixels);
			bitmap.pixels_dirty = true;
			display.revision += 1;
		"copyChannel" :
			if (args.size() != 5 || !(args[0] is Dictionary) || !(args[1] is Dictionary) || !(args[2] is Dictionary)) :
				return {"status": ERR_INVALID_PARAMETER};
			var source : Image = args[0].get("image");
			var source_channel : int = [1, 2, 4, 8].find(_int32(_number(args[3])));
			var destination_channel : int = [1, 2, 4, 8].find(_int32(_number(args[4])));
			if (source == null || source_channel < 0 || destination_channel < 0) :
				return {"status": ERR_INVALID_PARAMETER};
			if (destination_channel == 3 && !bitmap.transparent) :
				return {"status": OK};
			var fields : Dictionary = _properties(args[1]);
			var source_rect := Rect2i(int(fields.get("x", 0)), int(fields.get("y", 0)),
				int(fields.get("width", 0)), int(fields.get("height", 0)));
			var point : Dictionary = _properties(args[2]);
			var destination := Vector2i(int(point.get("x", 0)), int(point.get("y", 0)));
			var clipped : Rect2i = source_rect.intersection(Rect2i(Vector2i.ZERO, source.get_size()));
			var target_rect := Rect2i(destination + clipped.position - source_rect.position, clipped.size);
			var target_clip : Rect2i = target_rect.intersection(Rect2i(Vector2i.ZERO, image.get_size()));
			if (!target_clip.has_area()) :
				return {"status": OK};
			clipped.position += target_clip.position - target_rect.position;
			var input : PackedByteArray = source.get_data();
			var output : PackedByteArray = image.get_data();
			var source_width : int = source.get_width();
			var output_width : int = image.get_width();
			for y : int in range(target_clip.size.y) :
				var src : int = ((clipped.position.y + y) * source_width + clipped.position.x) * 4 + source_channel;
				var dst : int = ((target_clip.position.y + y) * output_width + target_clip.position.x) * 4 + destination_channel;
				for x : int in range(target_clip.size.x) :
					output[dst + x * 4] = input[src + x * 4];
			image.set_data(output_width, image.get_height(), false, Image.FORMAT_RGBA8, output);
			bitmap.pixels_dirty = true;
			display.revision += 1;
		"colorTransform" :
			if (args.size() != 2 || !(args[0] is Dictionary) || !(args[1] is Dictionary)) :
				return {"status": ERR_INVALID_PARAMETER};
			var bounds : Dictionary = _properties(args[0]);
			var region := Rect2i(int(bounds.get("x", 0)), int(bounds.get("y", 0)),
				int(bounds.get("width", 0)), int(bounds.get("height", 0)));
			region = region.intersection(Rect2i(Vector2i.ZERO, image.get_size()));
			if (!region.has_area()) :
				return {"status": OK};
			var change : Dictionary = _properties(args[1]);
			var red_multiply : float = float(change.get("redMultiplier", 1.0));
			var green_multiply : float = float(change.get("greenMultiplier", 1.0));
			var blue_multiply : float = float(change.get("blueMultiplier", 1.0));
			var alpha_multiply : float = float(change.get("alphaMultiplier", 1.0));
			var red_add : float = float(change.get("redOffset", 0.0));
			var green_add : float = float(change.get("greenOffset", 0.0));
			var blue_add : float = float(change.get("blueOffset", 0.0));
			var alpha_add : float = float(change.get("alphaOffset", 0.0));
			var pixels : PackedByteArray = image.get_data();
			var stride : int = image.get_width() * 4;
			for y : int in range(region.position.y, region.end.y) :
				var row : int = y * stride;
				for x : int in range(region.position.x, region.end.x) :
					var offset : int = row + x * 4;
					pixels[offset] = clampi(roundi(pixels[offset] * red_multiply + red_add), 0, 255);
					pixels[offset + 1] = clampi(roundi(pixels[offset + 1] * green_multiply + green_add), 0, 255);
					pixels[offset + 2] = clampi(roundi(pixels[offset + 2] * blue_multiply + blue_add), 0, 255);
					pixels[offset + 3] = clampi(roundi(pixels[offset + 3] * alpha_multiply + alpha_add), 0, 255);
			image.set_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, pixels);
			bitmap.pixels_dirty = true;
			display.revision += 1;
		"setPixel", "setPixel32", "getPixel", "getPixel32" :
			if (args.size() < 2 || (name.begins_with("set") && args.size() != 3)) :
				return {"status": ERR_INVALID_PARAMETER};
			var point := Vector2i(_int32(_number(args[0])), _int32(_number(args[1])));
			if (!Rect2i(Vector2i.ZERO, image.get_size()).has_point(point)) :
				return {"status": OK, "value": 0};
			var previous : Color = image.get_pixelv(point);
			if (name.begins_with("get")) :
				var rgba : int = previous.to_rgba32();
				return {"status": OK, "value": ((rgba & 255) << 24) | (rgba >> 8) if name == "getPixel32" else rgba >> 8};
			var color : Color = _pixel_color(_int32(_number(args[2])) & 0xffffffff, bitmap.transparent);
			if (name == "setPixel") :
				color.a = previous.a;
			image.set_pixelv(point, color);
			bitmap.pixels_dirty = true;
			display.revision += 1;
		_ :
			return {"status": ERR_UNAVAILABLE};
	return {"status": OK};

func _draw_bitmap(bitmap : Dictionary, image : Image, args : Array) -> Error :
	if (args.is_empty() || args.size() > 7 || !(args[0] is Dictionary)) :
		return ERR_INVALID_PARAMETER;
	var drawable : Dictionary = args[0];
	if (drawable.has("bitmap_ref")) :
		drawable = _objects.get(drawable.bitmap_ref, {});
	var source : Image = drawable.get("image");
	if (source == null) :
		return ERR_UNAVAILABLE;
	var transform : Transform2D = Transform2D.IDENTITY;
	if (args.size() >= 2 && args[1] != null) :
		if (!(args[1] is Dictionary) || !args[1].get("matrix_object", false)) :
			return ERR_INVALID_PARAMETER;
		transform = _matrix_transform(args[1]);
	if (!transform.is_finite()) :
		return ERR_INVALID_PARAMETER;
	if (is_zero_approx(transform.determinant())) :
		return OK;
	var color : Dictionary = _properties(args[2]) if args.size() >= 3 && args[2] is Dictionary else {};
	var multiply := Color(float(color.get("redMultiplier", 1.0)), float(color.get("greenMultiplier", 1.0)),
		float(color.get("blueMultiplier", 1.0)), float(color.get("alphaMultiplier", 1.0)));
	var offset := Color(float(color.get("redOffset", 0.0)), float(color.get("greenOffset", 0.0)),
		float(color.get("blueOffset", 0.0)), float(color.get("alphaOffset", 0.0))) / 255.0;
	var blend : String = _string(args[3]) if args.size() >= 4 && args[3] != null else "normal";
	if (!(blend in ["normal", "layer", "add", "multiply", "screen", "subtract", "alpha", "erase"])) :
		return ERR_UNAVAILABLE;
	var limit := Rect2i(Vector2i.ZERO, image.get_size());
	if (args.size() >= 5 && args[4] is Dictionary) :
		var clip : Rect2 = _rectangle_value(args[4]);
		limit = limit.intersection(Rect2i(clip));
	var original := Rect2(Vector2.ZERO, Vector2(source.get_size()));
	var transformed : Rect2 = transform * original;
	var raster := Rect2i(Vector2i(transformed.position.floor()), Vector2i(transformed.end.ceil() - transformed.position.floor()));
	var visible : Rect2i = raster.intersection(limit);
	if (!visible.has_area()) :
		return OK;
	var smooth : bool = args.size() >= 6 && _truthy(args[5]);
	var rectilinear : bool = is_zero_approx(transform.x.y) && is_zero_approx(transform.y.x);
	if (rectilinear && multiply == Color.WHITE && offset == Color(0, 0, 0, 0) && blend in ["normal", "layer"]
			&& raster.size.x * raster.size.y <= MAX_BITMAP_PIXELS) :
		var scaled : Image = source;
		if (raster.size != source.get_size() || transform.x.x < 0.0 || transform.y.y < 0.0 || source == image) :
			scaled = source.duplicate();
			if (raster.size != scaled.get_size()) :
				scaled.resize(raster.size.x, raster.size.y, Image.INTERPOLATE_BILINEAR if smooth else Image.INTERPOLATE_NEAREST);
			if (transform.x.x < 0.0) :
				scaled.flip_x();
			if (transform.y.y < 0.0) :
				scaled.flip_y();
		image.blend_rect(scaled, Rect2i(visible.position - raster.position, visible.size), visible.position);
	else :
		var inverse : Transform2D = transform.affine_inverse();
		if (source == image) :
			source = source.duplicate();
		var source_width : int = source.get_width();
		var source_height : int = source.get_height();
		var source_data : PackedByteArray = source.get_data();
		var target_data : PackedByteArray = image.get_data();
		var target_width : int = image.get_width();
		var target_height : int = image.get_height();
		# Sampling through PackedByteArray avoids two engine calls per pixel.
		var plain : bool = multiply == Color.WHITE && offset == Color(0, 0, 0, 0) && blend in ["normal", "layer"];
		for y : int in range(visible.position.y, visible.end.y) :
			var target_row : int = y * target_width;
			for x : int in range(visible.position.x, visible.end.x) :
				var point : Vector2 = inverse * Vector2(x + 0.5, y + 0.5);
				var sample_x : int = int(floorf(point.x));
				var sample_y : int = int(floorf(point.y));
				if (sample_x < 0 || sample_y < 0 || sample_x >= source_width || sample_y >= source_height) :
					continue;
				var sample : int = (sample_y * source_width + sample_x) * 4;
				var target : int = (target_row + x) * 4;
				if (plain && source_data[sample + 3] == 255 && bitmap.transparent) :
					target_data[target] = source_data[sample];
					target_data[target + 1] = source_data[sample + 1];
					target_data[target + 2] = source_data[sample + 2];
					target_data[target + 3] = 255;
					continue;
				var front := Color(source_data[sample] / 255.0, source_data[sample + 1] / 255.0,
					source_data[sample + 2] / 255.0, source_data[sample + 3] / 255.0);
				if (!plain) :
					front = (front * multiply + offset).clamp();
				var back := Color(target_data[target] / 255.0, target_data[target + 1] / 255.0,
					target_data[target + 2] / 255.0, target_data[target + 3] / 255.0);
				var result : Color = back.blend(front) if plain else _blend_pixel(back, front, blend);
				if (!bitmap.transparent) :
					result.a = 1.0;
				target_data[target] = roundi(result.r * 255.0);
				target_data[target + 1] = roundi(result.g * 255.0);
				target_data[target + 2] = roundi(result.b * 255.0);
				target_data[target + 3] = roundi(result.a * 255.0);
		image.set_data(target_width, target_height, false, Image.FORMAT_RGBA8, target_data);
	bitmap.pixels_dirty = true;
	display.revision += 1;
	return OK;

func _blend_pixel(back : Color, front : Color, mode : String) -> Color :
	if (mode == "alpha" || mode == "erase") :
		back.a *= front.a if mode == "alpha" else 1.0 - front.a;
		return back;
	var a := Vector3(back.r, back.g, back.b);
	var b := Vector3(front.r, front.g, front.b);
	match mode :
		"add": b = (a + b).clamp(Vector3.ZERO, Vector3.ONE);
		"subtract": b = (a - b).clamp(Vector3.ZERO, Vector3.ONE);
		"multiply": b = a * b;
		"screen": b = Vector3.ONE - (Vector3.ONE - a) * (Vector3.ONE - b);
	return back.blend(Color(b.x, b.y, b.z, front.a));

func _release_bitmap(bitmap : Dictionary) -> void :
	var image : Image = bitmap.get("image");
	if (image != null) :
		_bitmap_pixels -= image.get_width() * image.get_height();
		bitmap.erase("image");
		bitmap.erase("texture");

func _pixel_color(argb : int, transparent : bool) -> Color :
	return Color.hex(((argb << 8) & 0xffffffff) | (argb >> 24 if transparent else 255));

func _lexical_owner(name : String, scope : Array[Dictionary], receiver : Dictionary,
		descriptor : Dictionary) -> Dictionary :
	for index : int in range(scope.size() - 1, -1, -1) :
		if (!is_same(scope[index], globals) && _properties(scope[index]).has(name)) :
			return scope[index];
	if (_properties(receiver).has(name)) :
		return receiver;
	if (descriptor.has("unit")) :
		var class_object : Dictionary = _linked.get(Vector2i(descriptor.unit, descriptor.index), {});
		if (_properties(class_object).has(name) || !_instance_method(class_object, name).is_empty()) :
			return class_object;
	return globals;

func _construct(descriptor : Dictionary, receiver : Dictionary, arguments : Array, trace_output : Callable, depth : int) -> Error :
	if (descriptor.has("builtin")) :
		var builtin : String = descriptor.builtin;
		if (builtin == "Object") :
			if (!arguments.is_empty()) :
				return ERR_UNAVAILABLE;
			if (receiver.get("instance_class", {}).get("builtin") == "Object") :
				receiver.plain_object = true;
				receiver.properties = {};
			return OK;
		if (builtin in ["Error", "TypeError", "RangeError", "ArgumentError"]) :
			if (arguments.size() > 2) :
				return ERR_INVALID_PARAMETER;
			receiver.error_object = true;
			receiver.properties = {"name": builtin, "message": _string(arguments[0]) if !arguments.is_empty() else "",
				"errorID": _int32(_number(arguments[1])) if arguments.size() > 1 else 0};
			return OK;
		if (builtin == "flash.events.EventDispatcher") :
			if (arguments.size() > 1) :
				return ERR_INVALID_PARAMETER;
			receiver.event_dispatcher = true;
			if (!arguments.is_empty() && arguments[0] != null) :
				if (!(arguments[0] is Dictionary)) :
					return ERR_INVALID_PARAMETER;
				receiver.event_target = _property_value(arguments[0]);
			return OK;
		if (builtin == "flash.events.Event") :
			if (arguments.is_empty() || arguments.size() > 3) :
				return ERR_INVALID_PARAMETER;
			receiver.event_type = _string(arguments[0]);
			receiver.properties = {"type": receiver.event_type,
				"bubbles": arguments.size() > 1 && _truthy(arguments[1]),
				"cancelable": arguments.size() > 2 && _truthy(arguments[2])};
			return OK;
		if (builtin in ["flash.filters.GlowFilter", "flash.filters.BlurFilter"]) :
			var glow : bool = builtin == "flash.filters.GlowFilter";
			var field_names : PackedStringArray = ["color", "alpha", "blurX", "blurY", "strength", "quality", "inner", "knockout"] if glow else ["blurX", "blurY", "quality"];
			var defaults : Array = [0xff0000, 1.0, 6.0, 6.0, 2.0, 1, false, false] if glow else [4.0, 4.0, 1];
			if (arguments.size() > field_names.size()) :
				return ERR_INVALID_PARAMETER;
			receiver.properties = {};
			receiver.filter_type = 2 if glow else 1;
			for index : int in range(field_names.size()) :
				receiver.properties[field_names[index]] = arguments[index] if index < arguments.size() else defaults[index];
			return OK;
		if (builtin == "flash.text.TextField") :
			if (!arguments.is_empty()) :
				return ERR_INVALID_PARAMETER;
			receiver.text_field = true;
			receiver.properties = {"text": "", "width": 100.0, "height": 100.0, "textColor": 0,
				"size": 12, "autoSize": "none", "type": "dynamic", "selectable": true};
			return display.attach(receiver);
		if (builtin == "flash.text.TextFormat") :
			var fields : PackedStringArray = ["font", "size", "color", "bold", "italic", "underline",
				"url", "target", "align", "leftMargin", "rightMargin", "indent", "leading"];
			if (arguments.size() > fields.size()) :
				return ERR_INVALID_PARAMETER;
			receiver.text_format = true;
			receiver.properties = {};
			for index : int in range(arguments.size()) :
				receiver.properties[fields[index]] = arguments[index];
			return OK;
		if (builtin == "flash.display.BitmapData") :
			return _bitmap_data(receiver, arguments);
		if (builtin == "flash.media.Sound") :
			if (!arguments.is_empty()) :
				return ERR_UNAVAILABLE;
			receiver.sound = true;
			receiver.sound_data = {};
			var definition : Dictionary = receiver.get("instance_class", {});
			if (definition.has("unit")) :
				var abc : Abc = _decoded[definition.unit];
				var name : String = abc.qualified_name(abc.instances[definition.index].name);
				receiver.sound_data = _sound_symbols.get(name, {});
			return OK;
		if (builtin == "flash.media.SoundLoaderContext") :
			if (arguments.size() > 2) :
				return ERR_INVALID_PARAMETER;
			receiver.properties = {"bufferTime": _number(arguments[0]) if !arguments.is_empty() else 1000.0,
				"checkPolicyFile": arguments.size() > 1 && _truthy(arguments[1])};
			return OK;
		if (builtin == "flash.media.SoundTransform") :
			if (arguments.size() > 2) :
				return ERR_INVALID_PARAMETER;
			receiver.properties = {"volume": _number(arguments[0]) if !arguments.is_empty() else 1.0,
				"pan": _number(arguments[1]) if arguments.size() > 1 else 0.0};
			return OK;
		if (builtin == "flash.utils.ByteArray") :
			if (!arguments.is_empty()) :
				return ERR_INVALID_PARAMETER;
			var bytes : PackedByteArray = _binary_symbols.get(_class_name(receiver), PackedByteArray());
			receiver.byte_array = bytes;
			receiver.properties = {"position": 0, "length": bytes.size(), "endian": "bigEndian", "objectEncoding": 3};
			return OK;
		if (builtin == "flash.display.Bitmap") :
			if (arguments.size() > 3) :
				return ERR_INVALID_PARAMETER;
			if (!arguments.is_empty() && arguments[0] != null && !(arguments[0] is StringName && arguments[0] == UNDEFINED)) :
				if (!(arguments[0] is Dictionary) || !arguments[0].get("bitmap_data", false)) :
					return ERR_INVALID_PARAMETER;
				receiver.bitmap_ref = arguments[0].object_id;
			elif (_bitmap_symbols.has(_class_name(receiver))) :
				var data : Dictionary = {"instance_class": receiver.instance_class};
				var result : Error = _bitmap_data(data, []);
				if (result != OK) :
					return result;
				receiver.bitmap_ref = data.object_id;
			receiver.bitmap = true;
			return display.attach(receiver);
		if (builtin in ["flash.geom.Rectangle", "flash.geom.Point", "flash.geom.Matrix", "flash.geom.ColorTransform"]) :
			var fields : PackedStringArray;
			var defaults : PackedFloat64Array;
			match builtin :
				"flash.geom.Point" :
					fields = ["x", "y"];
					defaults = [0.0, 0.0];
				"flash.geom.Rectangle" :
					fields = ["x", "y", "width", "height"];
					defaults = [0.0, 0.0, 0.0, 0.0];
				"flash.geom.Matrix" :
					fields = ["a", "b", "c", "d", "tx", "ty"];
					defaults = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
				"flash.geom.ColorTransform" :
					fields = ["redMultiplier", "greenMultiplier", "blueMultiplier", "alphaMultiplier",
						"redOffset", "greenOffset", "blueOffset", "alphaOffset"];
					defaults = [1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0];
			if (arguments.size() > fields.size()) :
				return ERR_INVALID_PARAMETER;
			var properties : Dictionary = {};
			for index : int in range(fields.size()) :
				properties[fields[index]] = _number(arguments[index]) if index < arguments.size() else defaults[index];
			receiver.properties = properties;
			if (builtin == "flash.geom.Matrix") :
				receiver.matrix_object = true;
			elif (builtin == "flash.geom.Rectangle") :
				receiver.rectangle_object = true;
			return OK;
		if (builtin == "XML") :
			if (arguments.size() > 1) :
				return ERR_INVALID_PARAMETER;
			var text : String = _string(arguments[0]) if !arguments.is_empty() && arguments[0] != null else "";
			var decoded : Variant = _parse_xml(text);
			if (!(decoded is Dictionary)) :
				return decoded;
			receiver.merge(decoded, true);
			return OK;
		if (builtin == "RegExp") :
			if (arguments.size() > 2) :
				return ERR_INVALID_PARAMETER;
			var source : String = _string(arguments[0]) if !arguments.is_empty() else "";
			var flags : String = _string(arguments[1]) if arguments.size() > 1 else "";
			var modifiers : String = "";
			for flag : String in flags :
				if (flag in "imsx" && !modifiers.contains(flag)) :
					modifiers += flag;
				elif (flag != "g") :
					return ERR_INVALID_PARAMETER;
			if (source.length() > 4096) :
				return ERR_OUT_OF_MEMORY;
			var expression := RegEx.new();
			var code : Error = expression.compile(source if modifiers.is_empty() else "(?%s)%s" % [modifiers, source]);
			if (code != OK) :
				return code;
			receiver.regex = expression;
			receiver.regex_global = flags.contains("g");
			receiver.properties = {"source": source, "global": receiver.regex_global, "lastIndex": 0};
			return OK;
		if (builtin == "Array") :
			receiver.vector_elements = [];
			receiver.vector_fixed = false;
			receiver.sparse_array = true;
			if (arguments.size() == 1 && arguments[0] is int) :
				if (arguments[0] < 0 || arguments[0] > MAX_STORAGE) :
					return ERR_PARAMETER_RANGE_ERROR;
				receiver.vector_elements.resize(arguments[0]);
				receiver.vector_elements.fill(UNDEFINED);
			else :
				for argument : Variant in arguments :
					receiver.vector_elements.append(_collection_value(argument));
			return OK;
		if (builtin == "__AS3__.vec.Vector") :
			if (arguments.size() > 2 || (!arguments.is_empty() && !(arguments[0] is int))) :
				return ERR_INVALID_PARAMETER;
			var length : int = arguments[0] if !arguments.is_empty() else 0;
			if (length < 0 || length > MAX_STORAGE) :
				return ERR_OUT_OF_MEMORY;
			var elements : Array = [];
			elements.resize(length);
			receiver.vector_elements = elements;
			receiver.vector_fixed = arguments.size() == 2 && _truthy(arguments[1]);
			return OK;
		if (builtin == "flash.utils.Dictionary") :
			if (arguments.size() > 1) :
				return ERR_INVALID_PARAMETER;
			receiver.dictionary_entries = {};
			receiver.weak_keys = !arguments.is_empty() && _truthy(arguments[0]);
			return OK;
		if (builtin == "flash.net.URLLoader") :
			if (!arguments.is_empty()) :
				return ERR_UNAVAILABLE;
			receiver.url_loader = true;
			receiver.properties = {"dataFormat": "text", "data": null};
			return OK;
		if (builtin == "flash.net.URLRequest") :
			if (arguments.size() > 1 || (!arguments.is_empty() && !(arguments[0] is String))) :
				return ERR_INVALID_PARAMETER;
			receiver.url_request = true;
			receiver.url = "" if arguments.is_empty() else arguments[0];
			return OK;
		if (!arguments.is_empty()) :
			return ERR_UNAVAILABLE;
		if (builtin in ["flash.display.Sprite", "flash.display.MovieClip", "flash.display.Loader"]) :
			if (builtin == "flash.display.Loader") :
				receiver.loader = true;
			return display.attach(receiver);
		return OK;
	if (depth >= MAX_CALL_DEPTH) :
		return ERR_TIMEOUT;
	var unit : int = descriptor.unit;
	var abc : Abc = _decoded[unit];
	var instance : Dictionary = abc.instances[descriptor.index];
	_initialize_slots(abc, instance.traits, receiver);
	return _execute(unit, instance.init, trace_output, receiver, descriptor, arguments, depth);

func _parse_xml(text : String) -> Variant :
	text = text.strip_edges();
	if (text.is_empty()) :
		return {"xml_node": true, "xml_text": ""};
	var parser := XMLParser.new();
	var status : Error = parser.open_buffer(text.to_utf8_buffer());
	if (status != OK) :
		return status;
	var root : Dictionary = {};
	var stack : Array[Dictionary] = [];
	var count : int = 0;
	status = parser.read();
	while status == OK :
		match parser.get_node_type() :
			XMLParser.NODE_ELEMENT :
				count += 1;
				if (count > MAX_STORAGE || stack.size() >= MAX_CALL_DEPTH) :
					return ERR_OUT_OF_MEMORY;
				var name : String = parser.get_node_name();
				var element : Dictionary = {"xml_node": true, "xml_name": name, "xml_text": "",
					"xml_attributes": {}, "xml_children": {}};
				for index : int in range(parser.get_attribute_count()) :
					element.xml_attributes[parser.get_attribute_name(index)] = parser.get_attribute_value(index);
				if (stack.is_empty()) :
					if (!root.is_empty()) :
						return ERR_INVALID_DATA;
					root = element;
				else :
					var children : Dictionary = stack.back().xml_children;
					if (!children.has(name)) :
						children[name] = [];
					children[name].append(element);
				if (!parser.is_empty()) :
					stack.append(element);
			XMLParser.NODE_ELEMENT_END :
				if (stack.is_empty() || stack.back().xml_name != parser.get_node_name()) :
					return ERR_INVALID_DATA;
				stack.pop_back();
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA :
				if (!stack.is_empty()) :
					stack.back().xml_text += parser.get_node_data();
		status = parser.read();
	if (status != ERR_FILE_EOF || !stack.is_empty() || root.is_empty()) :
		return ERR_INVALID_DATA;
	return root;

func _describe_type(value : Variant) -> Variant :
	if (!(value is Dictionary) || !value.has("class")) :
		return null;
	var descriptor : Dictionary = value["class"];
	var elements : Dictionary = {};
	var qualified : String = descriptor.get("builtin", "");
	if (descriptor.has("unit")) :
		var abc : Abc = _decoded[descriptor.unit];
		qualified = abc.qualified_name(abc.instances[descriptor.index].name);
		for declaration : Dictionary in abc.classes[descriptor.index].traits :
			if (declaration.kind != 0 && declaration.kind != 6) :
				continue;
			var kind : String = "constant" if declaration.kind == 6 else "variable";
			if (!elements.has(kind)) :
				elements[kind] = [];
			var name : String = abc.qualified_name(declaration.name);
			var type_name : String = abc.qualified_name(declaration.value);
			elements[kind].append({"xml_node": true, "xml_attributes": {"name": name, "type": type_name}});
	return {"xml_node": true, "xml_attributes": {"name": qualified}, "xml_children": elements};

func _xml_member(object : Dictionary, name : Variant, attribute : bool) -> Variant :
	if (attribute) :
		var attributes : Dictionary = object.get("xml_attributes", {});
		var matches : Array = [];
		if (attributes.has(name)) :
			matches.append({"xml_node": true, "xml_text": attributes[name]});
		return {"xml_list": matches};
	if (object.has("xml_list")) :
		if (name is int) :
			return object.xml_list[name] if name >= 0 && name < object.xml_list.size() else UNDEFINED;
		var matches : Array = [];
		for child : Dictionary in object.xml_list :
			matches.append_array(child.get("xml_children", {}).get(name, []));
		return {"xml_list": matches};
	return {"xml_list": object.get("xml_children", {}).get(name, []).duplicate()};

func _enumeration(value : Variant) -> Array :
	if (!(value is Dictionary)) :
		return [];
	if (value.has("xml_list")) :
		return value.xml_list;
	if (value.has("vector_elements")) :
		return value.vector_elements;
	return [];

func _abc_constant(abc : Abc, index : int, kind : int) -> Variant :
	match kind :
		1: return abc.strings[index] if index < abc.strings.size() else UNDEFINED;
		3: return abc.integers[index] if index < abc.integers.size() else UNDEFINED;
		4: return abc.unsigned_integers[index] if index < abc.unsigned_integers.size() else UNDEFINED;
		6: return abc.doubles[index] if index < abc.doubles.size() else UNDEFINED;
		10, 11: return kind == 11;
		12: return null;
	return UNDEFINED;

func _initialize_slots(abc : Abc, declarations : Array, receiver : Dictionary) -> void :
	for declaration : Dictionary in declarations :
		if (declaration.kind != 0 && declaration.kind != 6) :
			continue;
		var name : String = abc.qualified_name(declaration.name);
		if (name.is_empty() || _properties(receiver).has(name)) :
			continue;
		if (!receiver.has("properties")) :
			receiver.properties = {};
		if (!receiver.has("slots")) :
			receiver.slots = {};
		var slot : int = declaration.id;
		if (slot == 0) :
			slot = 1;
			while receiver.slots.has(slot) :
				slot += 1;
		receiver.slots[slot] = name;
		var index : int = declaration.get("default_index", 0);
		var kind : int = declaration.get("default_kind", 0);
		var value : Variant = UNDEFINED;
		if (index == 0) :
			match abc.qualified_name(declaration.value) :
				"int", "uint": value = 0;
				"Number": value = NAN;
				"Boolean": value = false;
				"": value = UNDEFINED;
				_: value = null;
		else :
			value = _abc_constant(abc, index, kind);
		receiver.properties[name] = value;

func _execute(unit : int, method : int, trace_output : Callable, receiver : Dictionary,
		descriptor : Dictionary = {}, arguments : Array = [], depth : int = 0, output : Dictionary = {}) -> Error :
	var abc : Abc = _decoded[unit];
	var body : Dictionary = abc.bodies.get(method, {});
	if (body.is_empty() || body.locals < 1 || body.initial_scope > body.max_scope
			|| body.locals > MAX_STORAGE || body.stack > MAX_STORAGE || body.max_scope > MAX_STORAGE
			|| arguments.size() >= body.locals || depth >= MAX_CALL_DEPTH) :
		diagnostic = "invalid method body or call depth";
		return ERR_FILE_CORRUPT;
	var code = Reader.new(body.code);
	var stack : Array = [];
	var scope : Array[Dictionary] = [];
	var locals : Array = [];
	locals.resize(body.locals);
	locals.fill(UNDEFINED);
	locals[0] = receiver;
	for index : int in range(arguments.size()) :
		locals[index + 1] = arguments[index];
	var method_info : Dictionary = abc.methods[method];
	var optional : Array = method_info.get("optional", []);
	var first_optional : int = method_info.parameters.size() - optional.size();
	for index : int in range(optional.size()) :
		var slot : int = first_optional + index + 1;
		if (slot > arguments.size() && slot < locals.size()) :
			locals[slot] = _abc_constant(abc, optional[index].index, optional[index].kind);
	# getscopeobject indexes the local scope stack. The enclosing lexical scopes
	# are searched separately from the entries pushed by this method.
	_diagnostic = "";
	var code_size : int = body.code.size();
	while code.pos < code_size && !code.failed :
		var position : int = code.pos;
		var opcode : int = code.data[code.pos];
		code.pos += 1;
		_last_method = method;
		_last_offset = position;
		_last_opcode = opcode;
		_step_count += 1;
		if (_step_count >= 256) :
			_step_count = 0;
			_budget -= 256;
			if (_budget < 0) :
				return ERR_TIMEOUT;
		match opcode :
			0x02, 0x09 :
				pass;
			0x03 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				diagnostic += " threw %s" % _string(stack.pop_back());
				return FAILED;
			0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a :
				var offset : int = code.u8() | (code.u8() << 8) | (code.u8() << 16);
				if (offset & 0x800000) :
					offset -= 0x1000000;
				var take : bool = true;
				if (opcode in [0x11, 0x12]) :
					if (stack.is_empty()) :
						return ERR_FILE_CORRUPT;
					take = _truthy(stack.pop_back()) == (opcode == 0x11);
				elif (opcode != 0x10) :
					if (stack.size() < 2) :
						return ERR_FILE_CORRUPT;
					var right : Variant = stack.pop_back();
					var left : Variant = stack.pop_back();
					match opcode :
						0x13: take = _equals(left, right, false);
						0x14: take = !_equals(left, right, false);
						0x19: take = _equals(left, right, true);
						0x1a: take = !_equals(left, right, true);
						0x15: take = _less(left, right);
						0x16: take = _less(left, right) || _equals(left, right, false);
						0x17: take = _less(right, left);
						0x18: take = _less(right, left) || _equals(left, right, false);
						0x0c: take = !_less(left, right);
						0x0d: take = !(_less(left, right) || _equals(left, right, false));
						0x0e: take = !_less(right, left);
						0x0f: take = !(_less(right, left) || _equals(left, right, false));
				if (take) :
					var destination : int = code.pos + offset;
					if (destination < 0 || destination >= body.code.size()) :
						return ERR_FILE_CORRUPT;
					code.pos = destination;
			0x1d :
				if (scope.is_empty()) :
					return ERR_FILE_CORRUPT;
				scope.pop_back();
			0x20 :
				stack.append(null);
			0x21 :
				stack.append(UNDEFINED);
			0x23 :
				if (stack.size() < 2) :
					return ERR_FILE_CORRUPT;
				var index : int = _int32(_number(stack.pop_back())) - 1;
				var elements : Array = _enumeration(stack.pop_back());
				if (index < 0 || index >= elements.size()) :
					return ERR_PARAMETER_RANGE_ERROR;
				stack.append(_read_collection_value(elements[index]));
			0x24 :
				var value : int = code.u8();
				stack.append(value - 256 if value >= 128 else value);
			0x25 :
				var value : int = code.vu32() & 0xffff;
				stack.append(value - 65536 if value >= 32768 else value);
			0x26, 0x27 :
				stack.append(opcode == 0x26);
			0x28 :
				stack.append(NAN);
			0x29 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				stack.pop_back();
			0x2a :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				stack.append(stack.back());
			0x2c, 0x2d, 0x2e, 0x2f :
				var pool : Array;
				match opcode :
					0x2c: pool = abc.strings;
					0x2d: pool = abc.integers;
					0x2e: pool = abc.unsigned_integers;
					0x2f: pool = abc.doubles;
				var index : int = code.vu32();
				if (index >= pool.size()) :
					return ERR_FILE_CORRUPT;
				stack.append(pool[index]);
			0x30 :
				if (stack.is_empty() || !(stack.back() is Dictionary)) :
					return ERR_FILE_CORRUPT;
				scope.append(stack.pop_back());
			0x32 :
				var object_local : int = code.vu32();
				var index_local : int = code.vu32();
				if (code.failed || object_local >= locals.size() || index_local >= locals.size()) :
					return ERR_FILE_CORRUPT;
				var elements : Array = _enumeration(locals[object_local]);
				var next : int = _int32(_number(locals[index_local])) + 1;
				if (next >= 1 && next <= elements.size()) :
					locals[index_local] = next;
					stack.append(true);
				else :
					locals[object_local] = null;
					locals[index_local] = 0;
					stack.append(false);
			0x40 :
				var method_index : int = code.vu32();
				if (method_index >= abc.methods.size()) :
					return ERR_FILE_CORRUPT;
				stack.append({"unit": unit, "method": method_index, "receiver": receiver.get("display_id", -1)});
			0x41 :
				var argc : int = code.vu32();
				if (code.failed || argc + 2 > stack.size()) :
					return ERR_FILE_CORRUPT;
				var start : int = stack.size() - argc;
				var callback : Variant = stack[start - 2];
				var call_receiver : Variant = stack[start - 1];
				if (!(callback is Dictionary) || !callback.has("unit") || !callback.has("method")) :
					return ERR_UNAVAILABLE;
				if (callback.get("receiver", -1) >= 0) :
					call_receiver = display.node(callback.receiver);
				elif (callback.get("receiver_object", -1) >= 0) :
					call_receiver = _objects.get(callback.receiver_object, globals);
				if (!(call_receiver is Dictionary)) :
					call_receiver = globals;
				var operand_list : Array = stack.slice(start);
				stack.resize(start - 2);
				var returned : Dictionary = {};
				var status : Error = _execute(callback.unit, callback.method, trace_output, call_receiver,
					callback.get("owner", call_receiver.get("instance_class", {})), operand_list, depth + 1, returned);
				if (status != OK) :
					return status;
				stack.append(returned.get("value", UNDEFINED));
			0x45, 0x46, 0x4c, 0x4e, 0x4f :
				var name_index : int = code.vu32();
				var name : String = _select_name(abc, name_index, scope);
				var native_name : String = abc.local_name(name_index);
				var argc : int = code.vu32();
				if (code.failed || argc >= stack.size()) :
					return ERR_FILE_CORRUPT;
				var start : int = stack.size() - argc;
				var returns_value : bool = opcode in [0x45, 0x46, 0x4c];
				var super_call : bool = opcode in [0x45, 0x4e];
				if (name == "trace" && !super_call) :
					var text : PackedStringArray = [];
					for index : int in range(start, stack.size()) :
						text.append(_string(stack[index]));
					trace_output.call(" ".join(text).replace("\r", "\n"));
				elif (name in ["int", "uint", "Number", "Boolean", "String"] && !super_call
						&& argc <= 1 && is_same(stack[start - 1], globals)) :
					var argument : Variant = stack[start] if argc == 1 else UNDEFINED;
					if (argument is Dictionary && name != "Boolean") :
						var primitive : Dictionary = {};
						var conversion : Error = _to_primitive(argument, name == "String", trace_output, depth + 1, primitive);
						if (conversion != OK) :
							return conversion;
						argument = primitive.value;
					var converted : Variant;
					match name :
						"int": converted = _int32(_number(argument));
						"uint": converted = _int32(_number(argument)) & 0xffffffff;
						"Number": converted = _number(argument) if argc == 1 else 0.0;
						"Boolean": converted = _truthy(argument);
						"String": converted = _string(argument) if argc == 1 else "";
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(converted);
					continue;
				elif (name in ["parseFloat", "parseInt", "isNaN", "isFinite"] && !super_call
						&& is_same(stack[start - 1], globals)) :
					var argument : Variant = stack[start] if argc > 0 else UNDEFINED;
					var converted : Variant;
					match name :
						"parseFloat": converted = _parse_float(_string(argument));
						"parseInt": converted = _parse_int(_string(argument), _int32(_number(stack[start + 1])) if argc > 1 else 0);
						"isNaN": converted = is_nan(_number(argument));
						"isFinite": converted = is_finite(_number(argument));
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(converted);
					continue;
				elif (name == DESCRIBE_TYPE && !super_call && argc == 1) :
					var description : Variant = _describe_type(stack[start]);
					if (description == null) :
						return ERR_UNAVAILABLE;
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(description);
					continue;
				elif (name == GET_TIMER && !super_call && argc == 0) :
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(_virtual_ms);
					continue;
				elif (name == GET_CLASS_NAME && !super_call && argc == 1) :
					var class_name_string : String = _qualified_class_name(stack[start]);
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(class_name_string);
					continue;
				elif (name == GET_DEFINITION && !super_call && argc == 1 && stack[start] is String) :
					var symbol : String = stack[start].replace("::", ".");
					if (!globals.has(symbol) && _declarations.has(symbol)) :
						var loaded : Error = _init_script(_declarations[symbol], trace_output, depth + 1);
						if (loaded != OK) :
							return loaded;
					var definition : Variant = _read_collection_value(globals.get(symbol));
					if (definition == null && symbol in ROOT_CLASSES) :
						definition = {"class": {"builtin": symbol}};
					if (definition == null) :
						diagnostic += " definition '%s' is unavailable" % symbol;
						return ERR_UNAVAILABLE;
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(definition);
					continue;
				elif (name == "addFrameScript" && is_same(stack[start - 1], _document)) :
					if (argc % 2 != 0) :
						return ERR_INVALID_PARAMETER;
					for index : int in range(start, stack.size(), 2) :
						var frame : Variant = stack[index];
						var callback : Variant = stack[index + 1];
						if (!(frame is int) || frame < 0 || !(callback is Dictionary)
								|| !callback.has("unit") || !callback.has("method")) :
							return ERR_UNAVAILABLE;
						_frame_scripts[frame] = callback;
				else :
					var target : Variant = stack[start - 1];
					var arguments_list : Array = stack.slice(start);
					var status : Error = ERR_UNAVAILABLE;
					var value : Variant = UNDEFINED;
					if (super_call) :
						if (target is Dictionary && descriptor.has("base")) :
							var callback : Dictionary = _instance_method(target, name, descriptor.base);
							if (!callback.is_empty()) :
								var returned : Dictionary = {};
								status = _execute(callback.unit, callback.method, trace_output, target,
									callback.owner, arguments_list, depth + 1, returned);
								value = returned.get("value", UNDEFINED);
					elif (target is Dictionary && target.get("class", {}).get("builtin") == "flash.ui.Mouse") :
						status = OK if name in ["hide", "show"] && arguments_list.is_empty() else ERR_UNAVAILABLE;
						value = UNDEFINED;
					elif (target is Dictionary && target.get("class", {}).get("builtin") == "Math") :
						var operation : Dictionary = _math_method(name, arguments_list);
						status = operation.get("status", ERR_UNAVAILABLE);
						value = operation.get("value", UNDEFINED);
					elif (target is Dictionary && target.get("class", {}).get("builtin") == "flash.net.SharedObject"
							&& name == "getLocal" && argc == 1 && arguments_list[0] is String) :
						value = _get_shared_object(_unit_sources[unit], arguments_list[0]);
						status = OK if !value.is_empty() else ERR_OUT_OF_MEMORY;
					elif (target is Dictionary && target.has("shared_path") && name == "flush" && argc <= 1) :
						status = _flush_shared_object(target);
						value = "flushed";
					elif (target is Dictionary && target.has("shared_path") && name == "setProperty"
							&& argc == 2 && arguments_list[0] is String) :
						var data : Variant = _read_collection_value(_properties(target).data);
						var stored : Variant = _property_value(arguments_list[1]);
						if (data is Dictionary && (!(arguments_list[1] is Dictionary) || stored is Dictionary)) :
							_properties(data)[arguments_list[0]] = stored;
							status = OK;
					elif (target is Dictionary && target.has("byte_array")) :
						var operation : Dictionary = _byte_array_method(target, name, arguments_list);
						status = operation.get("status", ERR_UNAVAILABLE);
						value = operation.get("value", UNDEFINED);
					elif (target is Dictionary && target.get("sound", false) && name == "play" && argc <= 3) :
						status = OK;
						value = null;
						if (!target.sound_data.is_empty() && _audio_commands.size() < 256) :
							_next_channel += 1;
							var start_at : float = maxf(0, _number(arguments_list[0])) / 1000.0 if argc >= 1 else 0.0;
							var loops : int = clampi(_int32(_number(arguments_list[1])), 0, 65535) if argc >= 2 else 0;
							var volume : float = 1.0;
							if (argc == 3 && arguments_list[2] is Dictionary) :
								volume = clampf(_number(_properties(arguments_list[2]).get("volume", 1.0)), 0.0, 1.0);
							_audio_commands.append({"channel": _next_channel, "data": target.sound_data,
								"in_point": start_at, "loops": loops + 1, "volume": volume});
							value = {"sound_channel": _next_channel};
					elif (target is Dictionary && target.has("sound_channel") && name == "stop" && argc == 0) :
						if (_audio_commands.size() < 256) :
							_audio_commands.append({"channel": target.sound_channel, "stop": true});
						status = OK;
					elif (target is Dictionary && target.get("text_field", false) && name in ["setTextFormat", "appendText"]) :
						if (name == "setTextFormat" && !arguments_list.is_empty() && arguments_list[0] is Dictionary
								&& arguments_list[0].get("text_format", false)) :
							_apply_text_format(target, arguments_list[0]);
							status = OK;
						elif (name == "appendText" && arguments_list.size() == 1) :
							target.properties.text += _string(arguments_list[0]);
							display.revision += 1;
							status = OK;
					elif (target is Dictionary && target.get("bitmap_data", false)) :
						var operation : Dictionary = _bitmap_method(target, name, arguments_list);
						status = operation.status;
						value = operation.get("value", UNDEFINED);
					elif (target is Dictionary && target.get("matrix_object", false)) :
						var operation : Dictionary = _matrix_method(target, name, arguments_list);
						status = operation.get("status", ERR_UNAVAILABLE);
						value = operation.get("value", UNDEFINED);
					elif (target is Dictionary && target.get("rectangle_object", false)) :
						var operation : Dictionary = _rectangle_method(target, native_name, arguments_list);
						status = operation.get("status", ERR_UNAVAILABLE);
						value = operation.get("value", UNDEFINED);
					elif (target is Dictionary && target.has("graphics_id")) :
						status = display.graphics(target.graphics_id, name, arguments_list);
					elif (target is Dictionary && target.has("display_id") && name == "addChild"
							&& arguments_list.size() == 1 && arguments_list[0] is Dictionary) :
						status = display.add_child(target, arguments_list[0]);
						value = arguments_list[0];
					elif (target is Dictionary && (target.get("loader", false) || target.get("url_loader", false) || target.get("sound", false)) && name == "load"
							&& (arguments_list.size() == 1 || (target.get("sound", false) && arguments_list.size() == 2))
							&& arguments_list[0] is Dictionary
							&& arguments_list[0].get("url_request", false)) :
						status = _queue_load(target, arguments_list[0].url, _unit_sources[unit]);
					elif (target is Dictionary && (target.get("loader", false) || target.get("url_loader", false)) && name in ["unload", "close"]
							&& arguments_list.is_empty()) :
						if (name == "unload") :
							_unload(target);
						else :
							target.load_version = target.get("load_version", 0) + 1;
						status = OK;
					elif (target is Dictionary && name in ["addEventListener", "removeEventListener"] && arguments_list.size() >= 2
							&& arguments_list[1] is Dictionary && arguments_list[1].has("method")) :
						var event_type : Variant = arguments_list[0];
						var owner : Dictionary = {};
						if (target.has("display_id") && event_type is String) :
							owner = target;
						elif (target.has("loader_info_id") && event_type is String) :
							owner = display.node(target.loader_info_id);
						elif ((target.get("stage_object", false) || target.get("url_loader", false)
								|| target.get("event_dispatcher", false) || target.get("sound", false)) && event_type is String) :
							owner = target;
						if (!owner.is_empty()) :
							if (name == "removeEventListener") :
								_listeners(owner, event_type).erase(arguments_list[1]);
								if (event_type in ["enterFrame", "exitFrame"] && owner.has("display_id")
										&& _listeners(owner, event_type).is_empty()) :
									_frame_targets.erase(owner.display_id);
							else :
								if (!owner.has("listeners")) :
									owner.listeners = {};
								if (!owner.listeners.has(event_type)) :
									owner.listeners[event_type] = [];
								if (!owner.listeners[event_type].has(arguments_list[1])) :
									owner.listeners[event_type].append(arguments_list[1]);
								if (event_type in ["enterFrame", "exitFrame"] && owner.has("display_id")) :
									_frame_targets[owner.display_id] = true;
							status = OK;
					elif (target is Dictionary && name == "dispatchEvent" && arguments_list.size() == 1
							&& arguments_list[0] is Dictionary && arguments_list[0].has("event_type")) :
						var event : Dictionary = _properties(arguments_list[0]).duplicate();
						var event_target : Variant = _read_collection_value(target.get("event_target"));
						status = _dispatch_listeners(_listeners(target, arguments_list[0].event_type), event, trace_output,
							event_target if event_target is Dictionary else target);
						value = true;
					elif (target is Dictionary && (target.has("xml_node") || target.has("xml_list"))
							&& (native_name == "length" || name.ends_with(".length")) && argc == 0) :
						value = target.xml_list.size() if target.has("xml_list") else 1;
						status = OK;
					elif (target is Dictionary && (target.has("xml_node") || target.has("xml_list"))) :
						var operation : Dictionary = _string_method(_string(target), abc.local_name(name_index), arguments_list);
						status = operation.get("status", ERR_UNAVAILABLE);
						value = operation.get("value", UNDEFINED);
					elif (target is Dictionary && target.has("regex") && name in ["exec", "test"] && argc == 1) :
						var subject : String = _string(arguments_list[0]);
						var offset : int = _int32(_number(_properties(target).lastIndex)) if target.regex_global else 0;
						var found : RegExMatch = target.regex.search(subject, clampi(offset, 0, subject.length()));
						if (target.regex_global) :
							target.properties.lastIndex = found.get_end() if found != null else 0;
						value = found != null if name == "test" else _regex_match(target, subject, offset);
						status = OK;
					elif (target is Dictionary && target.has("vector_elements")) :
						match native_name :
							"indexOf", "lastIndexOf" :
								if (argc < 1 || argc > 2) :
									return ERR_INVALID_PARAMETER;
								var elements : Array = target.vector_elements;
								var start_index : int = _int32(_number(arguments_list[1])) if argc == 2 else (0 if native_name == "indexOf" else elements.size() - 1);
								if (start_index < 0) :
									start_index += elements.size();
								value = -1;
								var indexes : Array = range(maxi(start_index, 0), elements.size()) if native_name == "indexOf" else range(mini(elements.size() - 1, start_index), -1, -1);
								for index : int in indexes :
									if (_equals(_read_collection_value(elements[index]), arguments_list[0], true)) :
										value = index;
										break;
								status = OK;
							"splice" :
								if (argc < 1 || target.vector_fixed) :
									return ERR_INVALID_PARAMETER;
								var elements : Array = target.vector_elements;
								var start_index : int = _int32(_number(arguments_list[0]));
								start_index = clampi(elements.size() + start_index if start_index < 0 else start_index, 0, elements.size());
								var remove_count : int = clampi(_int32(_number(arguments_list[1])), 0, elements.size() - start_index) if argc >= 2 else elements.size() - start_index;
								if (elements.size() - remove_count + maxi(0, argc - 2) > MAX_STORAGE) :
									return ERR_OUT_OF_MEMORY;
								var removed : Array = elements.slice(start_index, start_index + remove_count);
								var replacement : Array = elements.slice(0, start_index);
								for index : int in range(2, argc) :
									replacement.append(_collection_value(arguments_list[index]));
								replacement.append_array(elements.slice(start_index + remove_count));
								target.vector_elements = replacement;
								value = _array_value(removed);
								status = OK;
							"push" :
								if (target.vector_fixed || target.vector_elements.size() + argc > MAX_STORAGE) :
									return ERR_OUT_OF_MEMORY;
								var converted : Array = [];
								for argument : Variant in arguments_list :
									var stored : Variant = _collection_value(argument);
									if (argument is Dictionary && !(stored is Dictionary)) :
										return ERR_UNAVAILABLE;
									converted.append(stored);
								target.vector_elements.append_array(converted);
								value = target.vector_elements.size();
								status = OK;
							"pop" :
								if (argc != 0 || target.vector_fixed) :
									return ERR_INVALID_PARAMETER;
								value = _read_collection_value(target.vector_elements.pop_back()) if !target.vector_elements.is_empty() else UNDEFINED;
								status = OK;
					elif (target is String) :
						var result : Dictionary = _string_method(target, native_name, arguments_list);
						status = result.get("status", ERR_UNAVAILABLE);
						value = result.get("value", UNDEFINED);
					if (status == ERR_UNAVAILABLE && !super_call && target is Dictionary) :
						var callback : Dictionary = _instance_method(target, name);
						if (callback.is_empty()) :
							var names : PackedStringArray = abc.lookup_names(name_index);
							for candidate : String in names :
								if (candidate == name) :
									continue;
								callback = _instance_method(target, candidate);
								if (!callback.is_empty()) :
									break;
						if (!callback.is_empty()) :
							var returned : Dictionary = {};
							status = _execute(callback.unit, callback.method, trace_output, target,
								callback.owner, arguments_list, depth + 1, returned);
							value = returned.get("value", UNDEFINED);
					if (status != OK) :
						diagnostic += " call '%s'" % name;
						if (target is Dictionary && target.has("instance_class")) :
							var receiver_class : Dictionary = target.instance_class;
							var receiver_name : String = receiver_class.get("builtin", "");
							if (receiver_class.has("unit")) :
								var receiver_abc : Abc = _decoded[receiver_class.unit];
								receiver_name = receiver_abc.qualified_name(receiver_abc.instances[receiver_class.index].name);
							diagnostic += " on %s" % receiver_name;
						if (name in ["addEventListener", "removeEventListener"] && !arguments_list.is_empty()) :
							diagnostic += " for event '%s'" % _string(arguments_list[0]);
							diagnostic += " receiver %s, handler %s" % [
								target.keys() if target is Dictionary else _string(target),
								arguments_list[1].keys() if arguments_list.size() > 1 && arguments_list[1] is Dictionary
								else (_string(arguments_list[1]) if arguments_list.size() > 1 else "missing")];
						return status;
					stack.resize(start - 1);
					if (returns_value) :
						stack.append(value);
					continue;
				stack.resize(start - 1);
				if (returns_value) :
					stack.append(UNDEFINED);
			0x47 :
				return ERR_FILE_CORRUPT if code.failed else OK;
			0x48 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				output.value = stack.pop_back();
				return OK;
			0x49 :
				var argc : int = code.vu32();
				if (code.failed || argc >= stack.size()) :
					return ERR_FILE_CORRUPT;
				if (!descriptor.has("base")) :
					return ERR_UNAVAILABLE;
				var operands : Array = stack.slice(stack.size() - argc);
				stack.resize(stack.size() - argc);
				var object : Variant = stack.pop_back();
				if (!(object is Dictionary)) :
					return ERR_UNAVAILABLE;
				var result : Error = _construct(descriptor.base, object, operands, trace_output, depth + 1);
				if (result != OK) :
					return result;
			0x42, 0x4a :
				var name : String = _select_name(abc, code.vu32(), scope) if opcode == 0x4a else "";
				var argc : int = code.vu32();
				if (code.failed || argc >= stack.size()) :
					return ERR_FILE_CORRUPT;
				var operands : Array = stack.slice(stack.size() - argc);
				stack.resize(stack.size() - argc);
				var target : Variant = stack.pop_back();
				if (!name.is_empty()) :
					if (_declarations.has(name) && !globals.has(name)) :
						var initialized : Error = _init_script(_declarations[name], trace_output, depth + 1);
						if (initialized != OK) :
							return initialized;
					target = _read_collection_value(_properties(target).get(name)) if target is Dictionary else null;
					if (target == null && name in ROOT_CLASSES) :
						target = {"class": {"builtin": name}};
				if (!(target is Dictionary) || !target.has("class")) :
					diagnostic += " unsupported constructor '%s'" % name;
					return ERR_UNAVAILABLE;
				var object : Dictionary = {"instance_class": target["class"]};
				var result : Error = _construct(target["class"], object, operands, trace_output, depth + 1);
				if (result != OK) :
					diagnostic += " constructing '%s' with %d arguments" % [name, argc];
					return result;
				stack.append(object);
			0x53 :
				var argc : int = code.vu32();
				if (code.failed || argc >= stack.size()) :
					return ERR_FILE_CORRUPT;
				var base : Variant = stack[stack.size() - 1 - argc];
				if (argc != 1 || !(base is Dictionary)
						|| base.get("class", {}).get("builtin") != "__AS3__.vec.Vector") :
					return ERR_UNAVAILABLE;
				var type : Variant = stack.pop_back();
				if (type != null && (!(type is Dictionary) || !type.has("class"))) :
					return ERR_UNAVAILABLE;
				stack[-1] = {"class": {"builtin": "__AS3__.vec.Vector",
					"element_type": type.get("class") if type is Dictionary else null}};
			0x57 :
				var activation : Dictionary = {};
				_initialize_slots(abc, body.traits, activation);
				stack.append(activation);
			0x55, 0x56 :
				var count : int = code.vu32();
				var required : int = count * (2 if opcode == 0x55 else 1);
				if (code.failed || required > stack.size()) :
					return ERR_FILE_CORRUPT;
				var first : int = stack.size() - required;
				if (opcode == 0x56) :
					var elements : Array = [];
					for index : int in range(first, stack.size()) :
						elements.append(_collection_value(stack[index]));
					stack.resize(first);
					stack.append({"vector_elements": elements, "vector_fixed": false, "sparse_array": true});
				else :
					var members : Dictionary = {};
					for index : int in range(first, stack.size(), 2) :
						var value : Variant = _property_value(stack[index + 1]);
						members[_string(stack[index])] = value;
					stack.resize(first);
					stack.append({"properties": members, "plain_object": true});
			0x58 :
				var index : int = code.vu32();
				if (code.failed || stack.is_empty() || index >= abc.classes.size()) :
					return ERR_FILE_CORRUPT;
				var base : Variant = stack.pop_back();
				var is_interface : bool = (abc.instances[index].flags & 4) != 0;
				if (!(base is Dictionary && base.has("class")) && !(base == null && is_interface)) :
					return ERR_UNAVAILABLE;
				var key := Vector2i(unit, index);
				var value : Dictionary = _linked.get(key, {});
				if (value.is_empty()) :
					var info : Dictionary = {"unit": unit, "index": index, "base": base["class"] if base != null else {}};
					value = {"class": info};
					_linked[key] = value;
					_initialize_slots(abc, abc.classes[index].traits, value);
					var error : Error = _execute(unit, abc.classes[index].init, trace_output, value, info, [], depth + 1);
					if (error != OK) :
						return error;
				stack.append(value);
			0x5d, 0x5e, 0x60 :
				var name_index : int = code.vu32();
				var name : String = _select_name(abc, name_index, scope);
				var owner : Dictionary = globals;
				for candidate : String in abc.lookup_names(name_index) :
					var candidate_owner : Dictionary = _lexical_owner(candidate, scope, receiver, descriptor);
					if (!is_same(candidate_owner, globals)) :
						name = candidate;
						owner = candidate_owner;
						break;
				if (name.is_empty()) :
					return ERR_UNAVAILABLE;
				var getter : Dictionary = {};
				if (is_same(owner, globals) && receiver.has("instance_class")) :
					for candidate : String in abc.lookup_names(name_index) :
						getter = _instance_method(receiver, candidate, null, 2);
						if (!getter.is_empty()) :
							name = candidate;
							owner = receiver;
							break;
				if (is_same(owner, globals) && receiver.has("instance_class")
						&& (name in ["addFrameScript", "addChild", "addEventListener", "stage"]
						|| !_instance_method(receiver, name).is_empty())) :
					owner = receiver;
				var properties : Dictionary = _properties(owner);
				if (opcode == 0x60) :
					if (!properties.has(name) && _declarations.has(name)) :
						var result : Error = _init_script(_declarations[name], trace_output, depth + 1);
						if (result != OK) :
							return result;
					if (name == "stage" && receiver.has("display_id")) :
						stack.append(_stage if _on_stage(receiver) else null);
					elif (!getter.is_empty()) :
						var returned : Dictionary = {};
						var status : Error = _execute(getter.unit, getter.method, trace_output,
							receiver, getter.owner, [], depth + 1, returned);
						if (status != OK) :
							diagnostic += " getter '%s'" % name;
							return status;
						stack.append(returned.get("value", UNDEFINED));
					elif (properties.has(name)) :
						stack.append(_read_collection_value(properties[name]));
					elif (name in ROOT_CLASSES) :
						stack.append({"class": {"builtin": name}});
					else :
						diagnostic += " unresolved definition %s" % [abc.lookup_names(name_index)];
						return ERR_UNAVAILABLE;
				else :
					if (opcode == 0x5d && !(name in GLOBAL_FUNCTIONS) && !properties.has(name)
							&& _instance_method(owner, name).is_empty()
							&& !_declarations.has(name) && !(name in ROOT_CLASSES) && !(receiver.has("instance_class") && is_same(owner, receiver))) :
						diagnostic += " unresolved property '%s'" % name;
						return ERR_UNAVAILABLE;
					stack.append(owner);
			0x61, 0x68 :
				var name_index : int = code.vu32();
				var late : bool = _late_name(abc, name_index);
				if (code.failed || stack.size() < 2 + int(late)) :
					return ERR_FILE_CORRUPT;
				var value : Variant = stack.pop_back();
				var key : Variant = stack.pop_back() if late else _select_name(abc, name_index, scope);
				var object : Variant = stack.pop_back();
				if (!(object is Dictionary)) :
					diagnostic += " assignment '%s' on %s" % [_string(key), _string(object)];
					return ERR_UNAVAILABLE;
				if (late && !object.has("dictionary_entries")) :
					key = _ordinary_property_key(object, key);
				if (object.has("dictionary_entries")) :
					var index : Variant = _collection_key(key);
					var stored : Variant = _collection_value(value);
					if (key is Dictionary && index == null) :
						diagnostic += " Dictionary key requires a managed object handle";
						return ERR_UNAVAILABLE;
					if (value is Dictionary && !(stored is Dictionary)) :
						diagnostic += " Dictionary value requires a managed object handle";
						return ERR_UNAVAILABLE;
					if (!object.dictionary_entries.has(index) && object.dictionary_entries.size() >= MAX_STORAGE) :
						return ERR_OUT_OF_MEMORY;
					object.dictionary_entries[index] = stored;
				elif (object.has("vector_elements") && key is int) :
					if (key < 0 || key >= MAX_STORAGE) :
						return ERR_PARAMETER_RANGE_ERROR;
					if (key >= object.vector_elements.size()) :
						if (!object.get("sparse_array", false)) :
							return ERR_PARAMETER_RANGE_ERROR;
						while object.vector_elements.size() <= key :
							object.vector_elements.append(UNDEFINED);
					var stored : Variant = _collection_value(value);
					if (value is Dictionary && !(stored is Dictionary)) :
						return ERR_UNAVAILABLE;
					object.vector_elements[key] = stored;
				elif (key is String && !key.is_empty()) :
					var name : String = key;
					var setter : Dictionary = _instance_method(object, name, null, 3);
					if (setter.is_empty()) :
						var candidates : PackedStringArray = abc.late_lookup_names(name_index, name) if late else abc.lookup_names(name_index);
						for candidate : String in candidates :
							if (candidate == name) :
								continue;
							setter = _instance_method(object, candidate, null, 3);
							if (!setter.is_empty()) :
								break;
					if (!setter.is_empty()) :
						var status : Error = _execute(setter.unit, setter.method, trace_output, object, setter.owner, [value], depth + 1);
						if (status != OK) :
							diagnostic += " setter '%s'" % name;
							return status;
					elif (object.has("vector_elements") && name == "length") :
						var requested : float = _number(value);
						if (!is_finite(requested) || requested < 0 || requested > MAX_STORAGE || requested != floorf(requested)
								|| (object.vector_fixed && int(requested) != object.vector_elements.size())) :
							return ERR_PARAMETER_RANGE_ERROR;
						var length : int = int(requested);
						var previous : int = object.vector_elements.size();
						object.vector_elements.resize(length);
						for index : int in range(previous, length) :
							object.vector_elements[index] = UNDEFINED;
					elif (object.get("bitmap", false) && name == "bitmapData") :
						if (value == null) :
							object.erase("bitmap_ref");
						elif (value is Dictionary && value.get("bitmap_data", false)) :
							object.bitmap_ref = value.object_id;
						else :
							return ERR_INVALID_PARAMETER;
						display.revision += 1;
					elif (object.has("display_id") && name == "filters" && value is Dictionary && value.has("vector_elements")) :
						var filters : Array[Dictionary] = [];
						for item : Variant in value.vector_elements :
							var filter : Variant = _read_collection_value(item);
							if (!(filter is Dictionary) || !filter.has("filter_type")) :
								return ERR_UNAVAILABLE;
							filters.append(_render_filter(filter));
						object.render_filters = filters;
						if (!object.has("properties")) :
							object.properties = {};
						object.properties.filters = _property_value(value);
						display.revision += 1;
					elif (object.get("text_field", false) && name == "defaultTextFormat" && value is Dictionary
							&& value.get("text_format", false)) :
						_apply_text_format(object, value);
					elif (object.get("text_field", false) && name in ["text", "width", "height", "textColor", "autoSize", "type"]) :
						object.properties[name] = _string(value) if name == "text" else value;
						display.revision += 1;
					elif (object.has("display_id") && name in ["x", "y"]) :
						if (!Display._number(value)) :
							return ERR_INVALID_PARAMETER;
						display.move(object, name, float(value));
					else :
						var slot_type : String = _slot_type(object, name);
						if (value is Dictionary && slot_type in ["String", "int", "uint", "Number", "Boolean"]) :
							var primitive : Dictionary = {};
							var conversion : Error = _to_primitive(value, slot_type == "String", trace_output, depth + 1, primitive);
							if (conversion != OK) :
								return conversion;
							value = primitive.value;
						if (slot_type == "String" && !(value is String) && value != null) :
							value = _string(value);
						elif (slot_type == "int" || slot_type == "uint") :
							value = _int32(_number(value));
						elif (slot_type == "Number") :
							value = _number(value);
						elif (slot_type == "Boolean") :
							value = _truthy(value);
						var stored : Variant = _property_value(value);
						if (value is Dictionary && !(stored is Dictionary)) :
							diagnostic += " assignment '%s' (%s)" % [name, value.keys()];
							return ERR_UNAVAILABLE;
						if (!is_same(object, globals) && !object.has("properties")) :
							object.properties = {};
						_properties(object)[name] = stored;
				else :
					return ERR_UNAVAILABLE;
			0x62, 0xd0, 0xd1, 0xd2, 0xd3 :
				var index : int = code.vu32() if opcode == 0x62 else opcode - 0xd0;
				if (index >= locals.size()) :
					return ERR_FILE_CORRUPT;
				stack.append(locals[index]);
			0x63, 0xd4, 0xd5, 0xd6, 0xd7 :
				var index : int = code.vu32() if opcode == 0x63 else opcode - 0xd4;
				if (index >= locals.size() || stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				locals[index] = stack.pop_back();
			0x64 :
				stack.append(globals);
			0x65 :
				var index : int = code.u8();
				if (index >= scope.size()) :
					return ERR_FILE_CORRUPT;
				stack.append(scope[index]);
			0x66 :
				var name_index : int = code.vu32();
				var late : bool = _late_name(abc, name_index);
				if (code.failed || stack.size() < 1 + int(late)) :
					return ERR_FILE_CORRUPT;
				var key : Variant = stack.pop_back() if late else _select_name(abc, name_index, scope);
				var object : Variant = stack.pop_back();
				if (object is String && key == "length") :
					@warning_ignore("integer_division")
					stack.append(object.to_utf16_buffer().size() / 2);
					continue;
				if (!(object is Dictionary)) :
					diagnostic += " property '%s' on %s" % [key, _string(object)];
					return ERR_UNAVAILABLE;
				if (late && !object.has("dictionary_entries")) :
					key = _ordinary_property_key(object, key);
				if (!late && key is String && !_properties(object).has(key)) :
					var names : PackedStringArray = abc.lookup_names(name_index);
					for candidate : String in names :
						if (_properties(object).has(candidate)) :
							key = candidate;
							break;
					if (!_properties(object).has(key) && abc.local_name(name_index) in names) :
						key = abc.local_name(name_index);
				if (object.has("xml_node") || object.has("xml_list")) :
					var name_kind : int = abc.names[name_index].kind if name_index > 0 && name_index < abc.names.size() else 0;
					var local_name : Variant = key;
					if (key is String) :
						local_name = abc.local_name(name_index) if !late else key;
					stack.append(_xml_member(object, local_name, name_kind in [13, 14, 16, 18, 28]));
					continue;
				if (object.has("dictionary_entries")) :
					var index : Variant = _collection_key(key);
					if (key is Dictionary && index == null) :
						return ERR_UNAVAILABLE;
					stack.append(_read_collection_value(object.dictionary_entries.get(index, UNDEFINED)));
					continue;
				if (object.has("vector_elements") && key is int) :
					if (key < 0 || key >= object.vector_elements.size()) :
						if (!object.get("sparse_array", false)) :
							return ERR_PARAMETER_RANGE_ERROR;
						stack.append(UNDEFINED);
					else :
						stack.append(_read_collection_value(object.vector_elements[key]));
					continue;
				if (!(key is String) || key.is_empty()) :
					return ERR_UNAVAILABLE;
				var name : String = key;
				var member_names : PackedStringArray = abc.late_lookup_names(name_index, name) if late else abc.lookup_names(name_index);
				if (late && !_properties(object).has(name)) :
					for candidate : String in member_names :
						if (_properties(object).has(candidate)) :
							name = candidate;
							break;
				var member : Variant = _properties(object).get(name, UNDEFINED);
				member = _read_collection_value(member);
				var class_info : Variant = object.get("class");
				var kind : Variant = (class_info as Dictionary).get("builtin") if class_info is Dictionary else null;
				if (kind != null) :
					if (kind == "Math") :
						member = {"E": exp(1.0), "LN2": log(2.0), "LN10": log(10.0), "LOG2E": 1.0 / log(2.0),
							"LOG10E": 1.0 / log(10.0), "PI": PI, "SQRT1_2": sqrt(0.5), "SQRT2": sqrt(2.0)}.get(name, UNDEFINED);
					elif (kind in ["Number", "int", "uint"]) :
						if (kind == "Number") :
							member = {"MAX_VALUE": 1.7976931348623157e308, "MIN_VALUE": 4.9406564584124654e-324,
								"NaN": NAN, "POSITIVE_INFINITY": INF, "NEGATIVE_INFINITY": -INF}.get(name, UNDEFINED);
						elif (name == "MAX_VALUE") :
							member = 0x7fffffff if kind == "int" else 0xffffffff;
						elif (name == "MIN_VALUE") :
							member = -0x80000000 if kind == "int" else 0;
					elif (kind == "flash.display.BitmapDataChannel") :
						member = {"RED": 1, "GREEN": 2, "BLUE": 4, "ALPHA": 8}.get(name, UNDEFINED);
					elif (kind == "flash.events.MouseEvent") :
						member = {"CLICK": "click", "DOUBLE_CLICK": "doubleClick", "MOUSE_DOWN": "mouseDown",
							"MOUSE_UP": "mouseUp", "MOUSE_MOVE": "mouseMove", "MOUSE_OVER": "mouseOver",
							"MOUSE_OUT": "mouseOut", "MOUSE_WHEEL": "mouseWheel", "ROLL_OVER": "rollOver",
							"ROLL_OUT": "rollOut"}.get(name, UNDEFINED);
					elif (kind == "flash.events.Event") :
						member = {"COMPLETE": "complete", "ENTER_FRAME": "enterFrame", "EXIT_FRAME": "exitFrame",
							"ADDED": "added", "REMOVED": "removed", "ADDED_TO_STAGE": "addedToStage",
							"REMOVED_FROM_STAGE": "removedFromStage", "RESIZE": "resize", "ACTIVATE": "activate",
							"DEACTIVATE": "deactivate", "INIT": "init", "MOUSE_LEAVE": "mouseLeave"}.get(name, UNDEFINED);
					elif (kind == "flash.events.KeyboardEvent" && name in ["KEY_DOWN", "KEY_UP"]) :
						member = "keyDown" if name == "KEY_DOWN" else "keyUp";
					elif (kind == "flash.events.IOErrorEvent" && name == "IO_ERROR") :
						member = "ioError";
					elif (kind == "flash.events.SecurityErrorEvent" && name == "SECURITY_ERROR") :
						member = "securityError";
					elif (kind == "flash.events.ProgressEvent" && name == "PROGRESS") :
						member = "progress";
					elif (kind == "flash.events.HTTPStatusEvent" && name == "HTTP_STATUS") :
						member = "httpStatus";
					elif (kind == "flash.display.StageScaleMode") :
						member = {"NO_SCALE": "noScale", "SHOW_ALL": "showAll", "EXACT_FIT": "exactFit", "NO_BORDER": "noBorder"}.get(name, UNDEFINED);
					elif (kind == "flash.text.TextFieldAutoSize" && name in ["CENTER", "LEFT", "RIGHT", "NONE"]) :
						member = name.to_lower();
					elif (kind == "flash.text.TextFieldType" && name in ["INPUT", "DYNAMIC"]) :
						member = name.to_lower();
					elif (kind == "flash.text.TextFormatAlign" && name in ["LEFT", "RIGHT", "CENTER", "JUSTIFY"]) :
						member = name.to_lower();
					elif (kind == "flash.display.StageQuality" && name in ["LOW", "MEDIUM", "HIGH", "BEST"]) :
						member = name.to_lower();
					elif (kind == "flash.ui.Keyboard") :
						member = _keyboard_constant(name);
					elif (kind == "flash.net.URLLoaderDataFormat" && name in ["TEXT", "BINARY", "VARIABLES"]) :
						member = name.to_lower();
					elif (kind == "flash.display.StageAlign") :
						member = {"TOP": "T", "BOTTOM": "B", "LEFT": "L", "RIGHT": "R",
							"TOP_LEFT": "TL", "TOP_RIGHT": "TR", "BOTTOM_LEFT": "BL", "BOTTOM_RIGHT": "BR"}.get(name, UNDEFINED);
				if (object.get("loader", false)) :
					if (name == "contentLoaderInfo") :
						member = {"loader_info_id": object.display_id};
					elif (name == "content") :
						member = display.node(object.loaded_id) if object.has("loaded_id") else null;
				if (object.get("bitmap_data", false)) :
					var image : Image = object.get("image");
					if (name == "width" && image != null) :
						member = image.get_width();
					elif (name == "height" && image != null) :
						member = image.get_height();
					elif (name == "transparent") :
						member = object.transparent;
				if (object.get("rectangle_object", false)) :
					var rectangle : Rect2 = _rectangle_value(object);
					match name :
						"left": member = rectangle.position.x;
						"top": member = rectangle.position.y;
						"right": member = rectangle.end.x;
						"bottom": member = rectangle.end.y;
				if (object.get("bitmap", false) && name == "bitmapData") :
					member = _objects.get(object.get("bitmap_ref", -1));
				if (object.has("vector_elements")) :
					if (name == "length") :
						member = object.vector_elements.size();
					elif (name == "fixed") :
						member = object.vector_fixed;
				if (object.has("display_id")) :
					match name :
						"graphics": member = {"graphics_id": object.display_id};
						"stage": member = _stage if _on_stage(object) else null;
						"x": member = object.position.x;
						"y": member = object.position.y;
				if (member is StringName && member == UNDEFINED) :
					var getter : Dictionary = _instance_method(object, name, null, 2);
					if (!getter.is_empty()) :
						var returned : Dictionary = {};
						var status : Error = _execute(getter.unit, getter.method, trace_output, object, getter.owner, [], depth + 1, returned);
						if (status != OK) :
							diagnostic += " getter '%s'" % name;
							return status;
						member = returned.get("value", UNDEFINED);
				if (member is StringName && member == UNDEFINED) :
					var callback : Dictionary = _instance_method(object, name);
					if (callback.is_empty()) :
						for candidate : String in member_names :
							callback = _instance_method(object, candidate);
							if (!callback.is_empty()) :
								break;
					if (!callback.is_empty()) :
						member = callback;
				stack.append(member);
			0x6c, 0x6d :
				var slot : int = code.vu32();
				if (code.failed || stack.size() < (2 if opcode == 0x6d else 1)) :
					return ERR_FILE_CORRUPT;
				var value : Variant = stack.pop_back() if opcode == 0x6d else UNDEFINED;
				var object : Variant = stack.pop_back();
				if (!(object is Dictionary) || !object.get("slots", {}).has(slot)) :
					diagnostic += " unknown slot %d" % slot;
					return ERR_UNAVAILABLE;
				var key : String = object.slots[slot];
				if (opcode == 0x6c) :
					stack.append(_read_collection_value(_properties(object).get(key, UNDEFINED)));
				else :
					var stored : Variant = _property_value(value);
					if (value is Dictionary && !(stored is Dictionary)) :
						return ERR_OUT_OF_MEMORY;
					_properties(object)[key] = stored;
			0x70, 0x73, 0x74, 0x75, 0x76, 0x81, 0x83, 0x84, 0x85, 0x88, 0x90, 0x91, 0x93, 0x97 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				var value : Variant = stack.pop_back();
				if (value is Dictionary && !(opcode in [0x76, 0x81])) :
					var primitive : Dictionary = {};
					var conversion : Error = _to_primitive(value, opcode in [0x70, 0x85], trace_output, depth + 1, primitive);
					if (conversion != OK) :
						return conversion;
					value = primitive.value;
				match opcode :
					0x70: stack.append(_string(value));
					0x85: stack.append(null if value == null || value is StringName else _string(value));
					0x73, 0x83: stack.append(_int32(_number(value)));
					0x74, 0x88: stack.append(_int32(_number(value)) & 0xffffffff);
					0x75, 0x84: stack.append(_number(value));
					0x76, 0x81: stack.append(_truthy(value));
					0x90: stack.append(-_number(value));
					0x91: stack.append(_number(value) + 1.0);
					0x93: stack.append(_number(value) - 1.0);
					0x97: stack.append(~_int32(_number(value)));
			0x80 :
				var expected : String = _select_name(abc, code.vu32(), scope);
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				var value : Variant = stack.back();
				if (value is StringName && value == UNDEFINED) :
					stack[-1] = null;
				elif (value != null && !_matches_type(value, expected)) :
					diagnostic += " coercion to '%s' from %s" % [expected, _string(stack.back())];
					return ERR_UNAVAILABLE;
			0x86, 0x87, 0xb2, 0xb3 :
				var expected : String;
				if (opcode in [0x86, 0xb2]) :
					expected = _select_name(abc, code.vu32(), scope);
				else :
					if (stack.size() < 2) :
						return ERR_FILE_CORRUPT;
					var target : Variant = stack.pop_back();
					if (!(target is Dictionary) || !target.has("class")) :
						return ERR_UNAVAILABLE;
					var class_info : Dictionary = target["class"];
					expected = class_info.get("builtin", "");
					if (class_info.has("unit")) :
						var class_abc : Abc = _decoded[class_info.unit];
						expected = class_abc.qualified_name(class_abc.instances[class_info.index].name);
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				var matched : bool = stack.back() != null && _matches_type(stack.back(), expected);
				if (opcode in [0xb2, 0xb3]) :
					stack[-1] = matched;
				elif (!matched) :
					stack[-1] = null;
			0x82 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
			0xa0, 0xa1, 0xa2, 0xa3 :
				if (stack.size() < 2) :
					return ERR_FILE_CORRUPT;
				var right : Variant = stack.pop_back();
				var left : Variant = stack.pop_back();
				if (opcode == 0xa0 && (left is String || right is String)) :
					stack.append(_string(left) + _string(right));
				else :
					match opcode :
						0xa0: stack.append(_number(left) + _number(right));
						0xa1: stack.append(_number(left) - _number(right));
						0xa2: stack.append(_number(left) * _number(right));
						0xa3: stack.append(_number(left) / _number(right));
			0x96 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				stack.append(!_truthy(stack.pop_back()));
			0x08, 0x92, 0x94, 0xc2, 0xc3 :
				var index : int = code.vu32();
				if (code.failed || index >= locals.size()) :
					return ERR_FILE_CORRUPT;
				match opcode :
					0x08: locals[index] = UNDEFINED;
					0x92: locals[index] = _number(locals[index]) + 1.0;
					0x94: locals[index] = _number(locals[index]) - 1.0;
					0xc2: locals[index] = _int32(float(_int32(_number(locals[index])) + 1));
					0xc3: locals[index] = _int32(float(_int32(_number(locals[index])) - 1));
			0xc0, 0xc1, 0xc4 :
				if (stack.is_empty()) :
					return ERR_FILE_CORRUPT;
				var value : int = _int32(_number(stack.pop_back()));
				var computed : int = -value if opcode == 0xc4 else value + (1 if opcode == 0xc0 else -1);
				stack.append(_int32(float(computed)));
			0xc5, 0xc6, 0xc7 :
				if (stack.size() < 2) :
					return ERR_FILE_CORRUPT;
				var right : int = _int32(_number(stack.pop_back()));
				var left : int = _int32(_number(stack.pop_back()));
				var computed : int = left + right if opcode == 0xc5 else (left - right if opcode == 0xc6 else left * right);
				var truncated : int = computed & 0xffffffff;
				stack.append(truncated - 0x100000000 if truncated >= 0x80000000 else truncated);
			0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa :
				if (stack.size() < 2) :
					return ERR_FILE_CORRUPT;
				var right : float = _number(stack.pop_back());
				var left : float = _number(stack.pop_back());
				var rhs : int = _int32(right);
				var lhs : int = _int32(left);
				match opcode :
					0xa4:
						stack.append(NAN if right == 0.0 || is_inf(left) else (left if is_inf(right) else fmod(left, right)));
					0xa5: stack.append(_int32(float(lhs << (rhs & 31))));
					0xa6: stack.append(lhs >> (rhs & 31));
					0xa7: stack.append((lhs & 0xffffffff) >> (rhs & 31));
					0xa8: stack.append(lhs & rhs);
					0xa9: stack.append(lhs | rhs);
					0xaa: stack.append(lhs ^ rhs);
			0xab, 0xac, 0xad, 0xae, 0xaf, 0xb0 :
				if (stack.size() < 2) :
					return ERR_FILE_CORRUPT;
				var right : Variant = stack.pop_back();
				var left : Variant = stack.pop_back();
				match opcode :
					0xab: stack.append(_equals(left, right, false));
					0xac: stack.append(_equals(left, right, true));
					0xad: stack.append(_less(left, right));
					0xae: stack.append(_less(left, right) || _equals(left, right, false));
					0xaf: stack.append(_less(right, left));
					0xb0: stack.append(_less(right, left) || _equals(left, right, false));
			0xef :
				code.u8();
				code.vu32();
				code.u8();
				code.vu32();
			0xf0, 0xf1 :
				code.vu32();
			_ :
				return ERR_UNAVAILABLE;
		if (stack.size() > body.stack || scope.size() > body.max_scope - body.initial_scope) :
			return ERR_FILE_CORRUPT;
	return ERR_FILE_CORRUPT;

func _ordinary_property_key(object : Dictionary, key : Variant) -> Variant :
	if (object.has("xml_list") || object.has("vector_elements")) :
		if (key is int || (key is float && is_finite(key) && key == floorf(key) && absf(key) <= 0xffffffff)) :
			return int(key);
		if (key is String && key.is_valid_int() && str(int(key)) == key) :
			return int(key);
	return _string(key);

func _collection_key(value : Variant) -> Variant :
	if (value is Dictionary) :
		if (value.has("display_id")) :
			return Vector2i(1, value.display_id);
		var id : int = _object_handle(value);
		return Vector2i(2, id) if id >= 0 else null;
	if (value is String && value.is_valid_int()) :
		# avmplus only treats canonical unsigned 28 bit values as integer keys.
		var index : int = value.to_int();
		if (index >= 0 && index <= 0x0fffffff && str(index) == value) :
			return index;
	return value;

func _collection_value(value : Variant) -> Variant :
	if (value is Dictionary) :
		if (value.has("display_id")) :
			return {"display_ref": value.display_id};
		var id : int = _object_handle(value);
		return {"object_ref": id} if id >= 0 else UNDEFINED;
	return value;

func _object_handle(value : Dictionary) -> int :
	if (value.has("object_id")) :
		return value.object_id;
	if (_objects.size() >= MAX_STORAGE || is_same(value, globals)) :
		return -1;
	var id : int = _next_object_id;
	_next_object_id += 1;
	value.object_id = id;
	_objects[id] = value;
	return id;

func _read_collection_value(value : Variant) -> Variant :
	if (value is Dictionary) :
		if (value.has("display_ref")) :
			return display.node(value.display_ref);
		if (value.has("class_ref")) :
			return _linked.get(value.class_ref);
		if (value.has("object_ref")) :
			return _objects.get(value.object_ref);
	return value;

func _properties(object : Dictionary) -> Dictionary :
	if (is_same(object, globals)) :
		return globals;
	if (object.has("type") && !object.has("instance_class")) :
		return object;
	if (object.has("properties")) :
		return object.properties;
	return {};

func _property_value(value : Variant) -> Variant :
	if (value is Dictionary && value.has("class")) :
		var info : Dictionary = value["class"];
		return {"class_ref": Vector2i(info.unit, info.index)} if info.has("unit") else value;
	return _collection_value(value);

func finish_update() -> void :
	_updates_since_collection += 1;
	if (_updates_since_collection >= 16) :
		_updates_since_collection = 0;
		_collect_display_objects();

# The display subset holds object identity through integer handles. Scan at a VM
# boundary where evaluation stacks are empty. Weak dictionaries do not root keys.
func _collect_display_objects() -> void :
	var live : Dictionary = {};
	var queue : Array[Vector2i] = [];
	var weak : Array[Dictionary] = [];
	_mark_handle(Vector2i(1, _document.get("display_id", -1)), live, queue);
	for listeners : Array in _stage.get("listeners", {}).values() :
		for listener : Dictionary in listeners :
			_mark_handle(Vector2i(1, listener.get("receiver", -1)), live, queue);
	for field : Variant in _properties(_stage).values() :
		_mark_value(field, live, queue, weak);
	for request : Dictionary in _pending_loads :
		_mark_handle(Vector2i(2 if request.get("url_loader", false) else 1, request.id), live, queue);
	for listener : Dictionary in _frame_scripts.values() :
		_mark_handle(Vector2i(1, listener.get("receiver", -1)), live, queue);
	for value : Variant in globals.values() :
		_mark_value(value, live, queue, weak);
	for id : int in _shared_objects.values() :
		_mark_handle(Vector2i(2, id), live, queue);
	for value : Dictionary in _linked.values() :
		for field : Variant in _properties(value).values() :
			_mark_value(field, live, queue, weak);
	var index : int = 0;
	var visible_nodes : Dictionary = {};
	while true :
		while index < queue.size() :
			var handle : Vector2i = queue[index];
			index += 1;
			var object : Dictionary;
			if (handle.x == 1) :
				object = display.node(handle.y);
				visible_nodes[handle.y] = true;
				_mark_handle(Vector2i(1, object.parent_id), live, queue);
				_mark_handle(Vector2i(2, object.get("bitmap_ref", -1)), live, queue);
				for child : int in object.children :
					_mark_handle(Vector2i(1, child), live, queue);
			else :
				object = _objects[handle.y];
				_mark_contents(object, live, queue, weak);
			for listeners : Array in object.get("listeners", {}).values() :
				for listener : Dictionary in listeners :
					_mark_handle(Vector2i(1, listener.get("receiver", -1)), live, queue);
			for value : Variant in _properties(object).values() :
				_mark_value(value, live, queue, weak);
			if (object.has("event_target")) :
				_mark_value(object.event_target, live, queue, weak);
		for entries : Dictionary in weak :
			for key : Variant in entries :
				if (!(key is Vector2i) || live.has(key)) :
					_mark_value(entries[key], live, queue, weak);
		if (index == queue.size()) :
			break;
	for entries : Dictionary in weak :
		for key : Variant in entries.keys() :
			if (key is Vector2i && !live.has(key)) :
				entries.erase(key);
	display.sweep(visible_nodes);
	for id : int in _objects.keys() :
		if (!live.has(Vector2i(2, id))) :
			_release_bitmap(_objects[id]);
			_objects.erase(id);

func _mark_value(value : Variant, live : Dictionary, queue : Array[Vector2i], weak : Array[Dictionary]) -> void :
	if (!(value is Dictionary)) :
		return;
	if (value.has("display_ref")) :
		_mark_handle(Vector2i(1, value.display_ref), live, queue);
	elif (value.has("object_ref")) :
		_mark_handle(Vector2i(2, value.object_ref), live, queue);
	else :
		_mark_contents(value, live, queue, weak);

func _mark_contents(value : Dictionary, live : Dictionary, queue : Array[Vector2i], weak : Array[Dictionary]) -> void :
	if (value.has("vector_elements")) :
		for item : Variant in value.vector_elements :
			_mark_value(item, live, queue, weak);
	elif (value.has("dictionary_entries")) :
		if (value.weak_keys) :
			weak.append(value.dictionary_entries);
		else :
			for key : Variant in value.dictionary_entries :
				if (key is Vector2i) :
					_mark_handle(key, live, queue);
				_mark_value(value.dictionary_entries[key], live, queue, weak);
	elif (value.has("method") && value.has("receiver")) :
		_mark_handle(Vector2i(1, value.receiver), live, queue);

func _mark_handle(handle : Vector2i, live : Dictionary, queue : Array[Vector2i]) -> void :
	if (handle.y < 0 || live.has(handle)) :
		return;
	if (handle.x == 1 && display.node(handle.y).is_empty() || handle.x == 2 && !_objects.has(handle.y)) :
		return;
	live[handle] = true;
	queue.append(handle);

func _late_name(abc : Abc, index : int) -> bool :
	return index > 0 && index < abc.names.size() && abc.names[index].kind in [27, 28];

func _class_name(object : Dictionary) -> String :
	var descriptor : Dictionary = object.get("instance_class", object.get("class", {}));
	if (descriptor.has("unit")) :
		var abc : Abc = _decoded[descriptor.unit];
		return abc.qualified_name(abc.instances[descriptor.index].name);
	return descriptor.get("builtin", "");

func _qualified_class_name(value : Variant) -> String :
	if (value is Dictionary) :
		var qualified : String = _class_name(value);
		if (qualified.is_empty()) :
			return "Object";
		var separator : int = qualified.rfind(".");
		return qualified.substr(0, separator) + "::" + qualified.substr(separator + 1) if separator >= 0 else qualified;
	if (value == null) :
		return "null";
	if (value is int) :
		return "int";
	if (value is float) :
		return "Number";
	if (value is bool) :
		return "Boolean";
	return "String" if value is String else "void";

func _matches_type(value : Variant, name : String) -> bool :
	if (name == "Object") :
		return true;
	if (name == "String") :
		return value is String;
	if (name == "Boolean") :
		return value is bool;
	if (name in ["Number", "int", "uint"]) :
		return value is int || value is float;
	if (!(value is Dictionary)) :
		return false;
	if (name == "XML") :
		return value.has("xml_node");
	if (name == "Class") :
		return value.has("class");
	if (name == "Function") :
		return value.has("method") && value.has("unit");
	if (name == "XMLList") :
		return value.has("xml_list");
	if (name == "flash.net.URLLoader") :
		return value.get("url_loader", false);
	if (name == "flash.net.SharedObject") :
		return value.has("shared_path");
	if (name == "flash.utils.ByteArray") :
		return value.has("byte_array");
	if (name == "Array") :
		return value.get("sparse_array", false);
	if (name == "flash.display.LoaderInfo") :
		return value.has("loader_info_id");
	if (name == "flash.display.BitmapData") :
		return value.get("bitmap_data", false);
	if (name == "flash.display.Stage") :
		return value.get("stage_object", false);
	var descriptor : Dictionary = value.get("instance_class", {});
	for depth : int in range(MAX_CALL_DEPTH) :
		if (descriptor.is_empty()) :
			break;
		if (descriptor.has("builtin")) :
			var builtin : String = descriptor.builtin;
			if (builtin == name) :
				return true;
			if (value.has("display_id") && name in ["flash.events.EventDispatcher", "flash.display.DisplayObject"]) :
				return true;
			return (builtin in ["flash.display.Sprite", "flash.display.MovieClip", "flash.display.Loader"]
				&& name in ["flash.display.InteractiveObject", "flash.display.DisplayObjectContainer", "flash.display.Sprite"]);
		var abc : Abc = _decoded[descriptor.unit];
		var instance : Dictionary = abc.instances[descriptor.index];
		if (abc.qualified_name(instance.name) == name) :
			return true;
		for interface_index : int in instance.interfaces :
			if (name in abc.lookup_names(interface_index)) :
				return true;
		descriptor = descriptor.base;
	return false;

func _keyboard_constant(name : String) -> Variant :
	if (name.length() == 1 && name >= "A" && name <= "Z") :
		return name.unicode_at(0);
	if (name.begins_with("NUMBER_") && name.length() == 8 && name.substr(7).is_valid_int()) :
		return 48 + int(name.substr(7));
	if (name.begins_with("F") && name.substr(1).is_valid_int()) :
		var index : int = int(name.substr(1));
		if (index >= 1 && index <= 15) :
			return 111 + index;
	return {"BACKSPACE": 8, "TAB": 9, "ENTER": 13, "SHIFT": 16, "CONTROL": 17, "ALTERNATE": 18,
		"CAPS_LOCK": 20, "ESCAPE": 27, "SPACE": 32, "PAGE_UP": 33, "PAGE_DOWN": 34, "END": 35,
		"HOME": 36, "LEFT": 37, "UP": 38, "RIGHT": 39, "DOWN": 40, "INSERT": 45, "DELETE": 46}.get(name, UNDEFINED);

func _array_value(elements : Array) -> Dictionary :
	return {"vector_elements": elements, "vector_fixed": false, "sparse_array": true};

func _regex_match(regex : Dictionary, subject : String, offset : int = 0) -> Variant :
	var found : RegExMatch = regex.regex.search(subject, offset);
	if (found == null) :
		return null;
	var result : Dictionary = _array_value(Array(found.strings));
	result.properties = {"index": found.get_start(), "input": subject};
	return result;

func _string_method(value : String, method : String, args : Array) -> Dictionary :
	var result : Variant;
	match method :
		"toString", "valueOf" :
			if (!args.is_empty()) :
				return {};
			result = value;
		"replace" :
			if (args.size() != 2 || !(args[1] is String)) :
				return {};
			if (args[0] is Dictionary && args[0].has("regex")) :
				result = args[0].regex.sub(value, args[1], args[0].regex_global);
			elif (args[0] is String) :
				result = value;
				var index : int = value.find(args[0]) if !args[0].is_empty() else 0;
				if (index >= 0) :
					result = value.substr(0, index) + args[1] + value.substr(index + args[0].length());
			else :
				return {};
		"split" :
			var limit : int = mini(int(_number(args[1])) & 0xffffffff, MAX_STORAGE) if args.size() > 1 else MAX_STORAGE;
			var elements : Array = [];
			if (args.is_empty()) :
				elements = [value];
			elif (args[0] is Dictionary && args[0].has("regex")) :
				var start : int = 0;
				for found : RegExMatch in args[0].regex.search_all(value) :
					if (elements.size() >= limit) :
						break;
					elements.append(value.substr(start, found.get_start() - start));
					start = found.get_end();
				elements.append(value.substr(start));
			elif (args[0] is String) :
				elements = Array(value.split(args[0]));
			else :
				return {};
			if (elements.size() > limit) :
				elements.resize(limit);
			result = _array_value(elements);
		"match" :
			if (args.size() != 1 || !(args[0] is Dictionary) || !args[0].has("regex")) :
				return {};
			var regex : Dictionary = args[0];
			if (regex.regex_global) :
				var elements : Array = [];
				for found : RegExMatch in regex.regex.search_all(value) :
					elements.append(found.get_string());
					if (elements.size() >= MAX_STORAGE) :
						break;
				result = _array_value(elements) if !elements.is_empty() else null;
			else :
				result = _regex_match(regex, value);
		"search" :
			if (args.size() != 1 || !(args[0] is Dictionary) || !args[0].has("regex")) :
				return {};
			var found : RegExMatch = args[0].regex.search(value);
			result = found.get_start() if found != null else -1;
		"toLowerCase" :
			result = value.to_lower();
		"indexOf", "lastIndexOf" :
			var needle : String = _string(args[0]) if !args.is_empty() else "undefined";
			var start : int = _int32(_number(args[1])) if args.size() > 1 else (0 if method == "indexOf" else value.length());
			result = value.find(needle, maxi(0, start)) if method == "indexOf" else value.rfind(needle, clampi(start, 0, value.length()));
		"substring" :
			var start : int = clampi(_int32(_number(args[0])), 0, value.length()) if !args.is_empty() else 0;
			var end : int = clampi(_int32(_number(args[1])), 0, value.length()) if args.size() > 1 else value.length();
			result = value.substr(mini(start, end), absi(end - start));
		"substr", "slice" :
			var start : int = _int32(_number(args[0])) if !args.is_empty() else 0;
			start = clampi(value.length() + start if start < 0 else start, 0, value.length());
			var count : int = value.length() - start;
			if (args.size() > 1) :
				var bound : int = _int32(_number(args[1]));
				if (method == "slice") :
					bound = value.length() + bound if bound < 0 else bound;
					count = maxi(0, clampi(bound, 0, value.length()) - start);
				else :
					count = clampi(bound, 0, count);
			result = value.substr(start, count);
		"toUpperCase" :
			result = value.to_upper();
		"charAt", "charCodeAt" :
			var index : int = _int32(_number(args[0])) if !args.is_empty() else 0;
			var units : PackedByteArray = value.to_utf16_buffer();
			if (index < 0 || index * 2 >= units.size()) :
				result = "" if method == "charAt" else NAN;
			else :
				var code : int = units.decode_u16(index * 2);
				if (method == "charCodeAt") :
					result = code;
				elif (code < 0xd800 || code >= 0xe000) :
					result = String.chr(code);
				else :
					return {};
		_ :
			return {};
	return {"status": OK, "value": result};

func _int32(value : float) -> int :
	if (!is_finite(value)) :
		return 0;
	var wrapped : int = int(fmod(floorf(absf(value)) * signf(value), 4294967296.0)) & 0xffffffff;
	return wrapped - 0x100000000 if wrapped >= 0x80000000 else wrapped;

func _to_primitive(object : Dictionary, prefer_string : bool, trace_output : Callable,
		depth : int, output : Dictionary) -> Error :
	var names : Array = ["toString", "valueOf"] if prefer_string else ["valueOf", "toString"];
	for name : String in names :
		var callback : Dictionary = _instance_method(object, name);
		if (callback.is_empty()) :
			if (name == "toString") :
				output.value = _string(object);
				return OK;
			continue;
		var returned : Dictionary = {};
		var status : Error = _execute(callback.unit, callback.method, trace_output, object, callback.owner, [], depth, returned);
		if (status != OK) :
			return status;
		var value : Variant = returned.get("value", UNDEFINED);
		if (!(value is Dictionary)) :
			output.value = value;
			return OK;
	return ERR_INVALID_DATA;

func _less(left : Variant, right : Variant) -> bool :
	if (left is String && right is String) :
		return left < right;
	return _number(left) < _number(right);

func _equals(left : Variant, right : Variant, strict : bool) -> bool :
	if (left is Dictionary || right is Dictionary) :
		return left is Dictionary && right is Dictionary && is_same(left, right);
	if (left is float && is_nan(left) || right is float && is_nan(right)) :
		return false;
	if (typeof(left) == typeof(right)) :
		return left == right;
	if ((left is int || left is float) && (right is int || right is float)) :
		return float(left) == float(right);
	if (strict) :
		return false;
	if (left == null || right == null || left is StringName || right is StringName) :
		return (left == null && right is StringName) || (right == null && left is StringName);
	return _number(left) == _number(right);

func _number(value : Variant) -> float :
	if (value == null) :
		return 0.0;
	if (value is int || value is float || value is bool) :
		return float(value);
	if (value is String) :
		var normalized : String = value.strip_edges();
		if (normalized.is_empty()) :
			return 0.0;
		if (normalized.is_valid_float()) :
			return normalized.to_float();
	return NAN;

func _math_method(name : String, args : Array) -> Dictionary :
	var left : float = _number(args[0]) if !args.is_empty() else NAN;
	var right : float = _number(args[1]) if args.size() > 1 else NAN;
	var value : float;
	match name :
		"abs": value = absf(left);
		"acos": value = acos(left);
		"asin": value = asin(left);
		"atan": value = atan(left);
		"atan2": value = atan2(left, right);
		"ceil": value = ceilf(left);
		"floor": value = floorf(left);
		"round": value = floorf(left + 0.5) if is_finite(left) else left;
		"sin": value = sin(left);
		"cos": value = cos(left);
		"tan": value = tan(left);
		"sqrt": value = sqrt(left);
		"pow": value = pow(left, right);
		"log": value = log(left);
		"exp": value = exp(left);
		"random": value = randf();
		"max", "min":
			value = -INF if name == "max" else INF;
			for item : Variant in args :
				var number : float = _number(item);
				if (is_nan(number)) :
					value = NAN;
					break;
				value = maxf(value, number) if name == "max" else minf(value, number);
		_: return {};
	return {"status": OK, "value": value};

func _parse_float(value : String) -> float :
	var expression := RegEx.create_from_string("^[+-]?(?:Infinity|(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?)");
	var result : RegExMatch = expression.search(value.strip_edges());
	if (result == null) :
		return NAN;
	var prefix : String = result.get_string();
	if (prefix.ends_with("Infinity")) :
		return -INF if prefix.begins_with("-") else INF;
	return prefix.to_float();

func _parse_int(value : String, radix : int) -> float :
	var text : String = value.strip_edges().to_lower();
	var direction : float = -1.0 if text.begins_with("-") else 1.0;
	if (text.begins_with("-") || text.begins_with("+")) :
		text = text.substr(1);
	if (radix == 0) :
		radix = 16 if text.begins_with("0x") else 10;
	if (radix == 16 && text.begins_with("0x")) :
		text = text.substr(2);
	if (radix < 2 || radix > 36) :
		return NAN;
	var result : float = 0.0;
	var length : int = 0;
	for character : String in text :
		var digit : int = "0123456789abcdefghijklmnopqrstuvwxyz".find(character);
		if (digit < 0 || digit >= radix) :
			break;
		result = result * radix + digit;
		length += 1;
	return direction * result if length > 0 else NAN;

func _truthy(value : Variant) -> bool :
	if (value == null || (value is StringName && value == UNDEFINED)) :
		return false;
	if (value is float && is_nan(value)) :
		return false;
	return true if value is Dictionary else bool(value);

func _string(value : Variant) -> String :
	if (value == null) :
		return "null";
	if (value is float) :
		if (is_nan(value)) :
			return "NaN";
		if (is_inf(value)) :
			return "Infinity" if value > 0.0 else "-Infinity";
		if (value == floorf(value) && absf(value) < 1.0e15) :
			return str(int(value));
	if (value is Dictionary) :
		if (value.get("error_object", false)) :
			var message : Dictionary = _properties(value);
			return str(message.name) + ": " + str(message.message) if !str(message.message).is_empty() else str(message.name);
		if (value.has("xml_text")) :
			return str(value.xml_text);
		if (value.has("xml_list")) :
			var parts : PackedStringArray = [];
			for child : Dictionary in value.xml_list :
				parts.append(_string(child));
			return "\n".join(parts);
		return "[object Object]";
	return str(value);
