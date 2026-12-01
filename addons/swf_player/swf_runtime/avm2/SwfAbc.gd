@tool
extends RefCounted;

# ABC sections are retained as plain data so separate players can share decoded definitions.
const Reader = SwfParser.Reader;
const MAX_TABLE_ENTRIES : int = 262144;

var lazy_init : bool = false;
var integers : Array[int] = [0];
var unsigned_integers : Array[int] = [0];
var doubles : Array[float] = [NAN];
var strings : Array[String] = [""];
var namespaces : Array[Dictionary] = [{}];
var namespace_sets : Array[PackedInt32Array] = [PackedInt32Array()];
var names : Array[Dictionary] = [{}];
var methods : Array[Dictionary] = [];
var instances : Array[Dictionary] = [];
var classes : Array[Dictionary] = [];
var scripts : Array[Dictionary] = [];
var bodies : Dictionary[int, Dictionary] = {};
var _reader : Reader;
var _lookup_cache : Dictionary = {};
var _local_cache : Dictionary = {};
var _qualified_cache : Dictionary = {};

static func from_swf_tag(tag : int, bytes : PackedByteArray) -> Variant :
	var body : PackedByteArray = bytes;
	var lazy : bool = false;
	if (tag == 82) :
		var header = Reader.new(bytes);
		lazy = (header.u32() & 1) != 0;
		header.string();
		if (header.failed) :
			return ERR_FILE_CORRUPT;
		body = header.bytes(header.remaining());
	var abc = new();
	abc.lazy_init = lazy;
	var error : Error = abc.decode(body);
	return abc if error == OK else error;

func decode(bytes : PackedByteArray) -> Error :
	_reader = Reader.new(bytes);
	var minor : int = _reader.u16();
	var major : int = _reader.u16();
	if (_reader.failed) :
		return ERR_FILE_CORRUPT;
	if (major != 46 || minor != 16) :
		return ERR_UNAVAILABLE;
	_read_pool();
	for index : int in range(_count()) :
		methods.append(_method());
		if (_reader.failed) :
			break;
	for index : int in range(_count()) :
		_u30(); # Name
		var entries : int = _count();
		_indices(entries * 2);
		if (_reader.failed) :
			break;
	var class_count : int = _count();
	for index : int in range(class_count) :
		var instance : Dictionary = {"name": _u30(), "super": _u30(), "flags": _reader.u8()};
		if (instance.flags & 8) :
			instance.protected_namespace = _u30();
		instance.interfaces = _indices(_count());
		instance.init = _u30();
		instance.traits = _traits();
		instances.append(instance);
		if (_reader.failed) :
			break;
	for index : int in range(class_count if !_reader.failed else 0) :
		classes.append({"init": _u30(), "traits": _traits()});
		if (_reader.failed) :
			break;
	for index : int in range(_count()) :
		scripts.append({"init": _u30(), "traits": _traits()});
		if (_reader.failed) :
			break;
	for index : int in range(_count()) :
		var method : int = _u30();
		if (method >= methods.size() || bodies.has(method)) :
			return ERR_FILE_CORRUPT;
		var body : Dictionary = {"stack": _u30(), "locals": _u30(), "initial_scope": _u30(), "max_scope": _u30()};
		body.code = _reader.bytes(_u30());
		var exceptions : Array[PackedInt32Array] = [];
		for exception : int in range(_count()) :
			exceptions.append(_indices(5));
			if (_reader.failed) :
				break;
		body.exceptions = exceptions;
		body.traits = _traits();
		bodies[method] = body;
		if (_reader.failed) :
			break;
	return ERR_FILE_CORRUPT if _reader.failed || _reader.remaining() != 0 else OK;

func qualified_name(index : int) -> String :
	if (index <= 0 || index >= names.size()) :
		return "";
	if (! _qualified_cache.has(index)) :
		var entry : Dictionary = names[index];
		_qualified_cache[index] = _scoped_name(entry.get("name", 0), entry.get("namespace", 0));
	return _qualified_cache[index];

func local_name(index : int) -> String :
	if (index <= 0 || index >= names.size()) :
		return "";
	if (! _local_cache.has(index)) :
		var string_index : int = names[index].get("name", 0);
		_local_cache[index] = strings[string_index] if string_index >= 0 && string_index < strings.size() else "";
	return _local_cache[index];

func late_lookup_names(index : int, local : String) -> PackedStringArray :
	var set_index : int = names[index].get("set", 0) if index > 0 && index < names.size() else 0;
	if (set_index == 0 || set_index >= namespace_sets.size()) :
		return PackedStringArray([local]);
	var result : PackedStringArray = [];
	for namespace_index : int in namespace_sets[set_index] :
		var prefix : String = _namespace_name(namespace_index);
		result.append(local if prefix.is_empty() else prefix + "." + local);
	return result;

func lookup_names(index : int) -> PackedStringArray :
	if (index <= 0 || index >= names.size()) :
		return PackedStringArray();
	if (_lookup_cache.has(index)) :
		return _lookup_cache[index];
	var entry : Dictionary = names[index];
	var set_index : int = entry.get("set", 0);
	var result : PackedStringArray = [];
	if (set_index <= 0 || set_index >= namespace_sets.size()) :
		result = PackedStringArray([qualified_name(index)]);
	else :
		for namespace_index : int in namespace_sets[set_index] :
			result.append(_scoped_name(entry.get("name", 0), namespace_index));
	_lookup_cache[index] = result;
	return result;

func _scoped_name(name_index : int, namespace_index : int) -> String :
	if (name_index == 0 || name_index >= strings.size()) :
		return "";
	var scope : String = _namespace_name(namespace_index);
	return strings[name_index] if scope.is_empty() else scope + "." + strings[name_index];

func _namespace_name(index : int) -> String :
	if (index <= 0 || index >= namespaces.size()) :
		return "";
	var scope : int = namespaces[index].name;
	return strings[scope] if scope > 0 && scope < strings.size() else "";

func _read_pool() -> void :
	for index : int in range(_count(true)) :
		var value : int = _reader.vu32();
		integers.append(value - 0x100000000 if value >= 0x80000000 else value);
		if (_reader.failed) :
			return;
	for index : int in range(_count(true)) :
		unsigned_integers.append(_reader.vu32());
		if (_reader.failed) :
			return;
	for index : int in range(_count(true)) :
		var bytes : PackedByteArray = _reader.bytes(8);
		if (_reader.failed) :
			return;
		doubles.append(bytes.decode_double(0));
	for index : int in range(_count(true)) :
		strings.append(_reader.bytes(_u30()).get_string_from_utf8());
		if (_reader.failed) :
			return;
	for index : int in range(_count(true)) :
		namespaces.append({"kind": _reader.u8(), "name": _u30()});
		if (_reader.failed) :
			return;
	for index : int in range(_count(true)) :
		namespace_sets.append(_indices(_count()));
		if (_reader.failed) :
			return;
	for index : int in range(_count(true)) :
		var kind : int = _reader.u8();
		var entry : Dictionary = {"kind": kind};
		match kind :
			7, 13 :
				entry["namespace"] = _u30();
				entry.name = _u30();
			15, 16 :
				entry.name = _u30();
			17, 18 :
				pass;
			9, 14 :
				entry.name = _u30();
				entry.set = _u30();
			27, 28 :
				entry.set = _u30();
			29 :
				entry.base = _u30();
				entry.parameters = _indices(_count());
			_ :
				_reader.failed = true;
		if (_reader.failed) :
			return;
		names.append(entry);

func _method() -> Dictionary :
	var parameter_count : int = _count();
	var method : Dictionary = {"return_type": _u30(), "parameters": _indices(parameter_count),
		"name": _u30(), "flags": _reader.u8()};
	if (method.flags & 8) :
		var optional : Array[Dictionary] = [];
		var optional_count : int = _count();
		if (optional_count > parameter_count) :
			_reader.failed = true;
			return method;
		for index : int in range(optional_count) :
			optional.append({"index": _u30(), "kind": _reader.u8()});
			if (_reader.failed) :
				return method;
		method.optional = optional;
	if (method.flags & 0x80) :
		method.parameter_names = _indices(parameter_count);
	return method;

func _traits() -> Array[Dictionary] :
	var result : Array[Dictionary] = [];
	for index : int in range(_count()) :
		var name : int = _u30();
		var flags : int = _reader.u8();
		var kind : int = flags & 15;
		var entry : Dictionary = {"name": name, "kind": kind, "id": _u30(), "value": _u30()};
		if (kind == 0 || kind == 6) :
			entry.default_index = _u30();
			if (entry.default_index != 0) :
				entry.default_kind = _reader.u8();
		elif (kind > 6) :
			_reader.failed = true;
		if (flags & 0x40) :
			entry.metadata = _indices(_count());
		if (_reader.failed) :
			break;
		result.append(entry);
	return result;

func _indices(size : int) -> PackedInt32Array :
	var result : PackedInt32Array = PackedInt32Array();
	for index : int in range(size) :
		result.append(_u30());
		if (_reader.failed) :
			break;
	return result;

func _count(pool : bool = false) -> int :
	var count : int = maxi(0, _u30() - int(pool));
	if (count > MAX_TABLE_ENTRIES || count > _reader.remaining()) :
		_reader.failed = true;
		return 0;
	return count;

func _u30() -> int :
	var value : int = _reader.vu32();
	if (value > 0x3fffffff) :
		_reader.failed = true;
		return 0;
	return value;
