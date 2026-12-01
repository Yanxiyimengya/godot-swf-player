@tool
class_name As3Object extends RefCounted;

## Root base class for all AOT-transpiled ActionScript 3 objects and built-in Flash classes.
## Generated user classes store traits in GDScript members with AS3 coercion.
## Dynamic properties are lazily allocated in _dyn only when accessed.

var _dyn : Dictionary;

static var _allocation_domain : Variant;
static var _write_collector : Variant;

# Diagnostic counters for dynamic property/method access (see As3Domain profiling).
static var profile_gets : int = 0;
static var profile_sets : int = 0;
static var profile_calls : int = 0;
# Per class.field write counts, only maintained while profiling is enabled.
# Class and field totals are kept separately so a site-table cap can never hide
# the actual hotspot.
static var profile_set_sites : Dictionary = {};
static var profile_set_classes : Dictionary = {};
static var profile_set_fields : Dictionary = {};
static var profile_sites_enabled : bool = false;
# Temporary audio tracing, enabled with SWF_AUDIO_TRACE=1.
static var trace_audio : bool = false;
static var trace_frame : int = 0;


# A derived GDScript constructor can omit super._init(). The member
# initializer still runs for every built-in and generated AS3 object.
var _gc_registered : bool = _register_allocation();

func _gc_can_cycle() -> bool :
	return true;

func _register_allocation() -> bool :
	if (_allocation_domain != null && _gc_can_cycle()) :
		_allocation_domain.track_object(self);
		return true;
	return false;

func _ensure_gc_tracked() -> void :
	if (!_gc_registered && _allocation_domain != null) :
		_allocation_domain.track_object(self);
		_gc_registered = true;

func _gc_write(value : Variant) -> void :
	if (_write_collector != null && (value is Object || value is Callable || value is Array || value is Dictionary)) :
		_write_collector.write_barrier(self, value);

func _as3_class_name() -> String :
	return "Object";

func _as3_is_type(type_name : String) -> bool :
	return type_name == "Object" || type_name == "*" || type_name == _as3_class_name();

func _as3_to_string() -> String :
	if (has_method(&"m_toString")) :
		return As3Rt.to_str(call(&"m_toString"));
	return "[object %s]" % _as3_class_name().get_slice(".", _as3_class_name().get_slice_count(".") - 1);

func _as3_value_of() -> Variant :
	if (has_method(&"m_valueOf")) :
		return call(&"m_valueOf");
	return self;

func _as3_get(key : Variant) -> Variant :
	profile_gets += 1;
	var k : String = As3Rt.to_str(key);
	var getter : StringName = StringName("_g_" + k);
	if (has_method(getter)) :
		return call(getter);
	var field : StringName = StringName("f_" + k);
	if (field in self) :
		return get(field);
	var method : StringName = StringName("m_" + k);
	if (has_method(method)) :
		return As3Rt.bind_method(self, method);
	if (_dyn != null && _dyn.has(k)) :
		return _dyn[k];
	return As3Rt.UNDEFINED;

## Records one dynamic write for the profiling Top lists. Generated AOT classes
## call this directly from their `_as3_set` match arms, so profiling can see
## real class.field hotspots instead of only the generic fallback path.
static func profile_set_site(cls : String, field : String) -> void :
	if (!profile_sites_enabled) :
		return;
	profile_set_classes[cls] = int(profile_set_classes.get(cls, 0)) + 1;
	profile_set_fields[field] = int(profile_set_fields.get(field, 0)) + 1;
	var site : String = cls + "." + field;
	if (profile_set_sites.has(site) || profile_set_sites.size() < 8192) :
		profile_set_sites[site] = int(profile_set_sites.get(site, 0)) + 1;
	else :
		profile_set_sites["__other__"] = int(profile_set_sites.get("__other__", 0)) + 1;

func _as3_set(key : Variant, val : Variant) -> void :
	profile_sets += 1;
	_gc_write(val);
	var k : String = As3Rt.to_str(key);
	profile_set_site(_as3_class_name(), k);
	var setter : StringName = StringName("_s_" + k);
	if (has_method(setter)) :
		call(setter, val);
		return;
	var field : StringName = StringName("f_" + k);
	if (field in self) :
		# Typed slot fallback: generated classes normally intercept their slots
		# in `_as3_set`, but fixtures and dynamic-only classes hit this path.
		var current : Variant = get(field);
		match typeof(current) :
			TYPE_INT: set(field, As3Rt.i32(val));
			TYPE_FLOAT: set(field, As3Rt.num(val));
			TYPE_BOOL: set(field, As3Rt.truthy(val));
			TYPE_STRING: set(field, As3Rt.coerce_s(val));
			_: set(field, val);
		return;
	if (_dyn == null) :
		_dyn = {};
		_ensure_gc_tracked();
	_dyn[k] = val;

func _as3_call(method_name : String, args : Array) -> Variant :
	profile_calls += 1;
	if (trace_audio && (method_name == "setVolume" || method_name == "fadeIn" || method_name == "FadeIn")) :
		print("ATRACE call ", _as3_class_name(), ".", method_name, " args=", args);
	var m : StringName = StringName("m_" + method_name);
	if (has_method(m)) :
		return callv(m, args);
	if (method_name == "toString") :
		return _as3_to_string();
	if (method_name == "valueOf") :
		return _as3_value_of();
	if (method_name == "hasOwnProperty" && !args.is_empty()) :
		return _as3_has(args[0]);
	# AS3 class type cast: MyClass(val) calls ClassObject::call on static holder S_u_i
	if (has_method(&"_ensure_cinit")) :
		var qn : String = _as3_class_name();
		var short_name : String = qn.get_slice(".", qn.get_slice_count(".") - 1);
		if (method_name == short_name) :
			if (args.is_empty() || args[0] == null || (args[0] is StringName && args[0] == As3Rt.UNDEFINED)) :
				return null;
			return args[0];
	if (_dyn != null && _dyn.has(method_name) && _dyn[method_name] is Callable) :
		return (_dyn[method_name] as Callable).callv(args);
	return As3Rt.UNDEFINED;

func _as3_has(key : Variant) -> bool :
	var k : String = As3Rt.to_str(key);
	if (StringName("f_" + k) in self) :
		return true;
	return _dyn != null && _dyn.has(k);

func _as3_delete(key : Variant) -> bool :
	if (_dyn != null) :
		_dyn.erase(As3Rt.to_str(key));
	return true;

func _as3_enum_keys() -> Array :
	return _dyn.keys() if _dyn != null else [];

func _as3_enum_values() -> Array :
	return _dyn.values() if _dyn != null else [];
