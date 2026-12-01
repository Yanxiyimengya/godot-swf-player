@tool
class_name As3Rt extends RefCounted;

## Static runtime helpers for AOT-transpiled ActionScript 3 code.
## Designed for minimal overhead on fast paths while preserving AS3 semantics.

const UNDEFINED : StringName = &"__as3_undefined__";

static func bind_method(receiver : As3Object, method : StringName) -> Callable :
	# A plain Godot Callable keeps only an object ID. Bind the receiver to
	# retain it as AS3 does, and consume that extra argument before invoking.
	return Callable(receiver, method).unbind(1).bind(receiver);

static func weak_method(listener : Callable) -> Callable :
	var receiver : Object = listener.get_object();
	if (receiver is As3Object && listener == bind_method(receiver, listener.get_method())) :
		return Callable(receiver, listener.get_method());
	return listener;

static func i32(v : Variant) -> int :
	if (v is int) :
		return i32_int(v);
	var n : float = num(v);
	if (!is_finite(n) || n == 0.0) :
		return 0;
	var t : int = int(fmod(floorf(n) if n > 0.0 else ceilf(n), 4294967296.0));
	if (t < 0) :
		t += 4294967296;
	return t - 4294967296 if t >= 2147483648 else t;

static func i32_int(v : int) -> int :
	var t : int = v & 0xffffffff;
	return t - 0x100000000 if t >= 0x80000000 else t;

static func u32(v : Variant) -> int :
	return i32(v) & 0xffffffff;

static func num(v : Variant) -> float :
	if (v is float) :
		return v;
	if (v is int) :
		return float(v);
	if (v is bool) :
		return 1.0 if v else 0.0;
	if (v == null) :
		return 0.0;
	if (v is StringName && v == UNDEFINED) :
		return NAN;
	if (v is String) :
		var s : String = v.strip_edges();
		if (s.is_empty()) :
			return 0.0;
		if (s.begins_with("0x") || s.begins_with("0X")) :
			var hex : String = s.substr(2);
			return float(hex.hex_to_int()) if hex.is_valid_hex_number(false) else NAN;
		return s.to_float() if s.is_valid_float() else NAN;
	if (v is As3Object) :
		var prim : Variant = v._as3_value_of();
		if (prim is Object) :
			prim = v._as3_to_string();
		return NAN if prim is Object else num(prim);
	return NAN;

static func truthy(v : Variant) -> bool :
	if (v is bool) :
		return v;
	if (v == null) :
		return false;
	if (v is int) :
		return v != 0;
	if (v is float) :
		return v != 0.0 && !is_nan(v);
	if (v is String) :
		return !v.is_empty();
	if (v is StringName) :
		return v != UNDEFINED;
	return true;

static func to_str(v : Variant) -> String :
	if (v is String) :
		return v;
	if (v == null) :
		return "null";
	if (v is StringName && v == UNDEFINED) :
		return "undefined";
	if (v is bool) :
		return "true" if v else "false";
	if (v is int) :
		return str(v);
	if (v is float) :
		if (is_nan(v)) :
			return "NaN";
		if (is_inf(v)) :
			return "-Infinity" if v < 0.0 else "Infinity";
		if (v == floorf(v) && absf(v) < 1e15) :
			return str(int(v));
		return str(v);
	if (v is As3Object) :
		return v._as3_to_string();
	return str(v);

static func coerce_s(v : Variant) -> Variant :
	if (v == null || (v is StringName && v == UNDEFINED)) :
		return null;
	return to_str(v);

static func add(a : Variant, b : Variant) -> Variant :
	if ((a is int || a is float) && (b is int || b is float)) :
		return float(a) + float(b);
	if (a is String || b is String) :
		return to_str(a) + to_str(b);
	return num(a) + num(b);

static func mod(a : float, b : float) -> float :
	if (b == 0.0 || is_inf(a)) :
		return NAN;
	if (is_inf(b)) :
		return a;
	return fmod(a, b);

static func eq(a : Variant, b : Variant, strict : bool) -> bool :
	if (strict) :
		if (a is StringName && a == UNDEFINED) :
			return b is StringName && b == UNDEFINED;
		if (b is StringName && b == UNDEFINED) :
			return false;
		if ((a is int || a is float) && (b is int || b is float)) :
			return float(a) == float(b);
		if (typeof(a) != typeof(b)) :
			return false;
		return a == b;
	var a_null : bool = a == null || (a is StringName && a == UNDEFINED);
	var b_null : bool = b == null || (b is StringName && b == UNDEFINED);
	if (a_null || b_null) :
		return a_null == b_null;
	if ((a is int || a is float) && (b is int || b is float)) :
		return float(a) == float(b);
	if (a is String && b is String) :
		return a == b;
	if ((a is As3Data.As3XML || a is As3Data.As3XMLList) && (b is String || b is As3Data.As3XML || b is As3Data.As3XMLList)) :
		return to_str(a) == to_str(b);
	if ((b is As3Data.As3XML || b is As3Data.As3XMLList) && a is String) :
		return to_str(a) == to_str(b);
	if (a is bool || b is bool || a is int || a is float || b is int || b is float) :
		return num(a) == num(b);
	return a == b;

static func lt(a : Variant, b : Variant) -> bool :
	if (a is String && b is String) :
		return a < b;
	return num(a) < num(b);

static func le(a : Variant, b : Variant) -> bool :
	if (a is String && b is String) :
		return a <= b;
	return num(a) <= num(b);

static func math_round(v : float) -> float :
	if (!is_finite(v)) :
		return v;
	return floorf(v + 0.5);

static func parse_float(s : String) -> float :
	var text : String = s.strip_edges();
	if (text.is_empty()) :
		return NAN;
	var idx : int = 0;
	if (text[0] == "+" || text[0] == "-") :
		idx = 1;
	var has_digit : bool = false;
	var has_dot : bool = false;
	while idx < text.length() :
		var ch : String = text[idx];
		if (ch >= "0" && ch <= "9") :
			has_digit = true;
			idx += 1;
		elif (ch == "." && !has_dot) :
			has_dot = true;
			idx += 1;
		elif ((ch == "e" || ch == "E") && has_digit) :
			var exp_start : int = idx + 1;
			if (exp_start < text.length() && (text[exp_start] == "+" || text[exp_start] == "-")) :
				exp_start += 1;
			var exp_end : int = exp_start;
			while exp_end < text.length() && text[exp_end] >= "0" && text[exp_end] <= "9" :
				exp_end += 1;
			if (exp_end > exp_start) :
				idx = exp_end;
			break;
		else :
			break;
	return text.substr(0, idx).to_float() if has_digit else NAN;

static func parse_int(s : String, radix : int = 0) -> float :
	var text : String = s.strip_edges();
	if (text.is_empty()) :
		return NAN;
	var sign_val : float = 1.0;
	if (text.begins_with("-")) :
		sign_val = -1.0;
		text = text.substr(1);
	elif (text.begins_with("+")) :
		text = text.substr(1);
	if ((radix == 0 || radix == 16) && (text.begins_with("0x") || text.begins_with("0X"))) :
		radix = 16;
		text = text.substr(2);
	elif (radix == 0) :
		radix = 10;
	if (radix < 2 || radix > 36) :
		return NAN;
	var total : float = 0.0;
	var found : bool = false;
	for i : int in range(text.length()) :
		var code : int = text.unicode_at(i);
		var digit : int = -1;
		if (code >= 48 && code <= 57) :
			digit = code - 48;
		elif (code >= 65 && code <= 90) :
			digit = code - 55;
		elif (code >= 97 && code <= 122) :
			digit = code - 87;
		if (digit < 0 || digit >= radix) :
			break;
		total = total * radix + digit;
		found = true;
	return sign_val * total if found else NAN;

## Dynamic property access fallback for untyped / Object / dynamic receivers.
static func getp(obj : Variant, key : Variant) -> Variant :
	if (obj == null || (obj is StringName && obj == UNDEFINED)) :
		return UNDEFINED;
	if (obj is String) :
		if (key is String) :
			if (obj == "Array") :
				match key :
					"CASEINSENSITIVE": return 1;
					"DESCENDING": return 2;
					"UNIQUESORT": return 4;
					"RETURNINDEXEDARRAY": return 8;
					"NUMERIC": return 16;
			elif (obj == "Number") :
				match key :
					"MAX_VALUE": return 1.7976931348623157e+308;
					"MIN_VALUE": return 4.9e-324;
					"NaN": return NAN;
					"POSITIVE_INFINITY": return INF;
					"NEGATIVE_INFINITY": return -INF;
			elif (obj == "int") :
				match key :
					"MAX_VALUE": return 2147483647;
					"MIN_VALUE": return -2147483648;
			elif (obj == "uint") :
				match key :
					"MAX_VALUE": return 4294967295;
					"MIN_VALUE": return 0;
			elif (obj == "flash.system.Capabilities") :
				return As3Data.As3Capabilities.get_prop(key);
			elif (obj == "flash.system.ApplicationDomain" && key == "currentDomain") :
				return As3Data.As3ApplicationDomain.new(As3Object._allocation_domain, null);
			elif (obj == "flash.media.SoundMixer" && key == "soundTransform") :
				var dom : Variant = As3Object._allocation_domain;
				return dom._global_sound_transform if dom != null else As3Data.As3SoundTransform.new();
			elif (obj == "flash.events.EventPhase") :
				match key :
					"CAPTURING_PHASE": return 1;
					"AT_TARGET": return 2;
					"BUBBLING_PHASE": return 3;
			elif (obj == "flash.events.TimerEvent") :
				match key :
					"TIMER": return "timer";
					"TIMER_COMPLETE": return "timerComplete";
			elif (obj == "flash.display.BlendMode") :
				return (key as String).to_lower();
			elif (obj == "flash.utils.Endian") :
				match key :
					"BIG_ENDIAN": return "bigEndian";
					"LITTLE_ENDIAN": return "littleEndian";
			elif (obj == "flash.utils.CompressionAlgorithm") :
				match key :
					"ZLIB": return "zlib";
					"DEFLATE": return "deflate";
					"LZMA": return "lzma";
			elif (obj == "flash.filters.BitmapFilterQuality") :
				match key :
					"LOW": return 1;
					"MEDIUM": return 2;
					"HIGH": return 3;
			elif (obj == "flash.filters.BitmapFilterType") :
				match key :
					"INNER": return "inner";
					"OUTER": return "outer";
					"FULL": return "full";
			elif (obj == "flash.filters.DisplacementMapFilterMode") :
				match key :
					"WRAP": return "wrap";
					"CLAMP": return "clamp";
					"IGNORE": return "ignore";
					"COLOR": return "color";
			elif (obj == "flash.display.GradientType") :
				match key :
					"LINEAR": return "linear";
					"RADIAL": return "radial";
			elif (obj == "flash.display.SpreadMethod") :
				match key :
					"PAD": return "pad";
					"REFLECT": return "reflect";
					"REPEAT": return "repeat";
			elif (obj == "flash.display.InterpolationMethod") :
				match key :
					"RGB": return "rgb";
					"LINEAR_RGB": return "linearRGB";
			elif (obj == "flash.display.GraphicsPathCommand") :
				match key :
					"NO_OP": return 0;
					"MOVE_TO": return 1;
					"LINE_TO": return 2;
					"CURVE_TO": return 3;
					"WIDE_MOVE_TO": return 4;
					"WIDE_LINE_TO": return 5;
					"CUBIC_CURVE_TO": return 6;
			elif (obj == "flash.display.GraphicsPathWinding") :
				match key :
					"EVEN_ODD": return "evenOdd";
					"NON_ZERO": return "nonZero";
			elif (obj == "flash.display.CapsStyle") :
				match key :
					"ROUND": return "round";
					"NONE": return "none";
					"SQUARE": return "square";
			elif (obj == "flash.display.JointStyle") :
				match key :
					"ROUND": return "round";
					"BEVEL": return "bevel";
					"MITER": return "miter";
			elif (obj == "flash.display.LineScaleMode") :
				match key :
					"NORMAL": return "normal";
					"VERTICAL": return "vertical";
					"HORIZONTAL": return "horizontal";
					"NONE": return "none";
			if (key == "length") :
				@warning_ignore("integer_division")
				return obj.to_utf16_buffer().size() / 2;
		return UNDEFINED;
	if (obj is As3Object) :
		return obj._as3_get(key);
	if (obj is Dictionary) :
		return obj.get(key, UNDEFINED);
	if (obj is Array) :
		if (key is int || key is float) :
			var idx : int = int(key);
			return obj[idx] if idx >= 0 && idx < obj.size() else UNDEFINED;
		if (str(key) == "length") :
			return obj.size();
	return UNDEFINED;

static func setp(obj : Variant, key : Variant, val : Variant) -> void :
	if (obj == null || (obj is StringName && obj == UNDEFINED)) :
		return;
	if (obj is String && obj == "flash.media.SoundMixer" && key == "soundTransform" && val is As3Data.As3SoundTransform) :
		var dom : Variant = As3Object._allocation_domain;
		if (dom != null) :
			dom._global_sound_transform = val;
		return;
	if (obj is As3Object) :
		obj._as3_set(key, val);
		return;
	if (obj is Dictionary) :
		if (As3Object._write_collector != null) :
			As3Object._write_collector.write_barrier(null, key);
			As3Object._write_collector.write_barrier(null, val);
		obj[key] = val;
		return;
	if (obj is Array) :
		if (key is int || key is float) :
			var idx : int = int(key);
			if (idx >= 0) :
				if (As3Object._write_collector != null) :
					As3Object._write_collector.write_barrier(null, val);
				while obj.size() <= idx :
					obj.append(UNDEFINED);
				obj[idx] = val;

static func callp(obj : Variant, method_name : String, args : Array) -> Variant :
	if (obj == null || (obj is StringName && obj == UNDEFINED)) :
		return UNDEFINED;
	if (obj is String) :
		if (obj == "flash.utils.describeType" || method_name == "describeType") :
			return describe_type(args[0] if !args.is_empty() else null);
		if (obj == "JSON") :
			if (method_name == "parse") :
				return As3Data.As3JSON.s_parse(to_str(args[0]) if args.size() > 0 else "", args[1] if args.size() > 1 else null);
			if (method_name == "stringify") :
				return As3Data.As3JSON.s_stringify(args[0] if args.size() > 0 else null,
					args[1] if args.size() > 1 else null, args[2] if args.size() > 2 else null);
		if (obj == "Date") :
			if (method_name == "now") : return As3Data.As3Date.s_now();
			if (method_name == "UTC") : return As3Data.As3Date.s_UTC(args);
			if (method_name == "parse") : return As3Data.As3Date.s_parse(to_str(args[0]) if args.size() > 0 else "");
		if (obj == "flash.geom.Point") :
			if (method_name == "distance") : return As3Geom.As3Point.s_distance(args[0], args[1]);
			if (method_name == "interpolate") : return As3Geom.As3Point.s_interpolate(args[0], args[1], num(args[2]));
			if (method_name == "polar") : return As3Geom.As3Point.s_polar(num(args[0]), num(args[1]));
		if (obj == "flash.media.SoundMixer") :
			var dom : Variant = As3Object._allocation_domain;
			if (method_name == "stopAll") :
				if (dom != null && dom.has_method("stop_all_sounds")) :
					dom.stop_all_sounds();
				return null;
			if (method_name == "areSoundsInaccessible") :
				return false;
		if (obj == "flash.utils.setTimeout" || method_name == "setTimeout") :
			var dom : Variant = As3Object._allocation_domain;
			if (dom != null && args.size() >= 2 && args[0] is Callable) :
				return dom.set_timeout(args[0], num(args[1]), args.slice(2));
			return 0;
		if (obj == "flash.utils.setInterval" || method_name == "setInterval") :
			var dom : Variant = As3Object._allocation_domain;
			if (dom != null && args.size() >= 2 && args[0] is Callable) :
				return dom.set_interval(args[0], num(args[1]), args.slice(2));
			return 0;
		if (obj == "flash.utils.clearTimeout" || obj == "flash.utils.clearInterval"
				|| method_name == "clearTimeout" || method_name == "clearInterval") :
			var dom : Variant = As3Object._allocation_domain;
			if (dom != null && args.size() >= 1) :
				dom.cancel_timer(i32(args[0]));
			return null;
		if (obj == "encodeURIComponent" || method_name == "encodeURIComponent" || obj == "encodeURI" || method_name == "encodeURI") :
			return to_str(args[0]).uri_encode() if args.size() > 0 else "";
		if (obj == "decodeURIComponent" || method_name == "decodeURIComponent" || obj == "decodeURI" || method_name == "decodeURI") :
			return to_str(args[0]).uri_decode() if args.size() > 0 else "";
		if (obj == "escape" || method_name == "escape") :
			return to_str(args[0]).uri_encode() if args.size() > 0 else "";
		if (obj == "unescape" || method_name == "unescape") :
			return to_str(args[0]).uri_decode() if args.size() > 0 else "";
		if (obj == "Array" && method_name == "Array") :
			if (args.size() == 1 && (args[0] is int || args[0] is float)) :
				var arr : Array = [];
				arr.resize(maxi(0, int(args[0])));
				arr.fill(UNDEFINED);
				return As3Data.As3Array.new(arr, false, true);
			return As3Data.As3Array.new(args.duplicate(), false, true);
		if (obj == "Object" && method_name == "Object") :
			if (args.is_empty() || args[0] == null || (args[0] is StringName && args[0] == UNDEFINED)) :
				return As3Object.new();
			return args[0];
		if (obj == "XML" && method_name == "XML") :
			if (!args.is_empty() && args[0] is As3Data.As3XML) : return args[0];
			return As3Data.As3XML.new(to_str(args[0]) if !args.is_empty() else "");
		if (obj == "XMLList" && method_name == "XMLList") :
			if (!args.is_empty() && args[0] is As3Data.As3XMLList) : return args[0];
			return As3Data.As3XMLList.new([args[0]] if (!args.is_empty() && args[0] is As3Data.As3XML) else []);
		if (obj == "RegExp" && method_name == "RegExp") :
			if (!args.is_empty() && args[0] is As3Data.As3RegExp) : return args[0];
			return As3Data.As3RegExp.new(to_str(args[0]) if args.size() >= 1 else "", to_str(args[1]) if args.size() >= 2 else "");
		if (obj == "Error" && method_name == "Error") :
			return As3Data.As3Error.new(args[0] if args.size() >= 1 else "", i32(args[1]) if args.size() >= 2 else 0);
		if ((obj.begins_with("flash.") || obj == "Function" || obj == "Class") && method_name == obj.get_slice(".", obj.get_slice_count(".") - 1)) :
			if (args.is_empty() || args[0] == null || (args[0] is StringName && args[0] == UNDEFINED)) :
				return null;
			return args[0];
		return str_method(obj, method_name, args);
	if (obj is As3Object) :
		return obj._as3_call(method_name, args);
	if (obj is int || obj is float || obj is bool) :
		match method_name :
			"toString":
				if (obj is int && !args.is_empty()) :
					var radix : int = i32(args[0]);
					if (radix >= 2 && radix <= 36 && radix != 10) :
						return _int_to_radix(obj, radix);
				return to_str(obj);
			"valueOf":
				return obj;
			"toFixed":
				var digits : int = clampi(i32(args[0]) if !args.is_empty() else 0, 0, 20);
				return ("%.*f" % [digits, num(obj)]);
		return UNDEFINED;
	if (obj is Callable) :
		return obj.callv(args);
	return UNDEFINED;

static func _int_to_radix(val : int, radix : int) -> String :
	if (val == 0) :
		return "0";
	var neg : bool = val < 0;
	var n : int = -val if neg else val;
	const DIGITS : String = "0123456789abcdefghijklmnopqrstuvwxyz";
	var out : String = "";
	while n > 0 :
		out = DIGITS[n % radix] + out;
		@warning_ignore("integer_division")
		n /= radix;
	return ("-" + out) if neg else out;

static func describe_type(target : Variant) -> As3Data.As3XML :
	var root := As3Data.As3XML.new();
	root.tag = "type";
	if (target == null || !(target is As3Object)) :
		return root;
	if (target.has_method(&"_ensure_cinit")) :
		target.call(&"_ensure_cinit");
	root.attrs["name"] = target._as3_class_name().replace(".", "::");
	for p : Dictionary in target.get_property_list() :
		var pname : String = p.name;
		if (!pname.begins_with("f_")) :
			continue;
		var key : String = pname.substr(2);
		var val : Variant = target.get(pname);
		var node := As3Data.As3XML.new();
		node.tag = "constant";
		node.attrs["name"] = key;
		if (val is As3Object) :
			node.attrs["type"] = val._as3_class_name();
		elif (val is String) :
			node.attrs["type"] = "String";
		elif (val is int) :
			node.attrs["type"] = "int";
		elif (val is float) :
			node.attrs["type"] = "Number";
		elif (val is bool) :
			node.attrs["type"] = "Boolean";
		else :
			node.attrs["type"] = "*";
		root.children.append(node);
	return root;

static func delp(obj : Variant, key : Variant) -> bool :
	if (obj is As3Object) :
		return obj._as3_delete(key);
	if (obj is Dictionary) :
		obj.erase(key);
		return true;
	return false;

static func has_in(key : Variant, obj : Variant) -> bool :
	if (obj is As3Object) :
		return obj._as3_has(key);
	if (obj is Dictionary) :
		return obj.has(key);
	return false;

static func enum_keys(obj : Variant) -> Array :
	if (obj is As3Object) :
		return obj._as3_enum_keys();
	if (obj is Dictionary) :
		return obj.keys();
	if (obj is Array) :
		return range(obj.size());
	return [];

static func enum_values(obj : Variant) -> Array :
	if (obj is As3Object) :
		return obj._as3_enum_values();
	if (obj is Dictionary) :
		return obj.values();
	if (obj is Array) :
		return obj;
	return [];

static func is_type(val : Variant, type_name : String) -> bool :
	if (val == null || (val is StringName && val == UNDEFINED)) :
		return false;
	match type_name :
		"Object", "*": return true;
		"int": return (val is int) || (val is float && is_finite(val) && val == floorf(val) && val >= -2147483648.0 && val <= 2147483647.0);
		"uint": return (val is int && val >= 0 && val <= 0xffffffff) || (val is float && is_finite(val) && val == floorf(val) && val >= 0.0 && val <= 4294967295.0);
		"Number": return val is int || val is float;
		"Boolean": return val is bool;
		"String": return val is String;
		"Function": return val is Callable;
		"Array": return val is As3Data.As3Array || val is Array;
	if (val is As3Object) :
		return val._as3_is_type(type_name);
	return false;

static func as_type(val : Variant, type_name : String) -> Variant :
	return val if is_type(val, type_name) else null;

static func str_method(value : String, method : String, args : Array) -> Variant :
	var argc : int = args.size();
	match method :
		"toLowerCase": return value.to_lower();
		"toUpperCase": return value.to_upper();
		"fromCharCode":
			var out_s := "";
			for a : Variant in args :
				out_s += char(u32(a) & 0xffff);
			return out_s;
		"charAt":
			var idx : int = i32(args[0]) if argc >= 1 else 0;
			return value.substr(idx, 1) if idx >= 0 && idx < value.length() else "";
		"charCodeAt":
			var idx : int = i32(args[0]) if argc >= 1 else 0;
			return float(value.unicode_at(idx)) if idx >= 0 && idx < value.length() else NAN;
		"indexOf":
			if (argc < 1) : return -1;
			var needle : String = to_str(args[0]);
			var start_i : int = clampi(i32(args[1]), 0, value.length()) if argc >= 2 else 0;
			return value.find(needle, start_i);
		"lastIndexOf":
			if (argc < 1) : return -1;
			var needle : String = to_str(args[0]);
			var start_i : int = i32(args[1]) if argc >= 2 else value.length();
			if (start_i < 0) : return -1;
			return value.rfind(needle, mini(start_i, value.length()));
		"substr":
			if (argc < 1) : return value;
			var start_i : int = i32(args[0]);
			if (start_i < 0) : start_i = maxi(0, value.length() + start_i);
			if (start_i >= value.length()) : return "";
			var length_i : int = i32(args[1]) if argc >= 2 && args[1] != null && !(args[1] is StringName) else value.length() - start_i;
			return value.substr(start_i, maxi(0, length_i));
		"substring":
			var a : int = clampi(i32(args[0]), 0, value.length()) if argc >= 1 else 0;
			var b : int = clampi(i32(args[1]), 0, value.length()) if argc >= 2 && args[1] != null && !(args[1] is StringName) else value.length();
			return value.substr(mini(a, b), absi(b - a));
		"slice":
			var a : int = i32(args[0]) if argc >= 1 else 0;
			var b : int = i32(args[1]) if argc >= 2 && args[1] != null && !(args[1] is StringName) else value.length();
			if (a < 0) : a = maxi(0, value.length() + a);
			if (b < 0) : b = maxi(0, value.length() + b);
			a = mini(a, value.length());
			b = mini(b, value.length());
			return value.substr(a, maxi(0, b - a));
		"split":
			var out := As3Data.As3Array.new();
			if (argc == 0 || args[0] == null || (args[0] is StringName && args[0] == UNDEFINED)) :
				out.elements.append(value);
				return out;
			var limit : int = clampi(i32(args[1]), 0, 16384) if argc >= 2 && args[1] != null && !(args[1] is StringName) else 16384;
			if (args[0] is As3Data.As3RegExp) :
				var rx : RegEx = args[0].regex;
				var pos : int = 0;
				while out.elements.size() < limit :
					var m : RegExMatch = rx.search(value, pos);
					if (m == null) :
						out.elements.append(value.substr(pos));
						break;
					out.elements.append(value.substr(pos, m.get_start() - pos));
					pos = maxi(m.get_end(), pos + 1);
					if (pos > value.length()) :
						break;
				return out;
			var sep : String = to_str(args[0]);
			if (sep.is_empty()) :
				for i : int in range(mini(value.length(), limit)) :
					out.elements.append(value.substr(i, 1));
			else :
				var parts : PackedStringArray = value.split(sep);
				for i : int in range(mini(parts.size(), limit)) :
					out.elements.append(parts[i]);
			return out;
		"replace":
			if (argc < 2) : return value;
			var rep : String = to_str(args[1]);
			if (args[0] is As3Data.As3RegExp) :
				var rx_obj : As3Data.As3RegExp = args[0];
				return rx_obj.regex.sub(value, rep, rx_obj.is_global);
			var pat : String = to_str(args[0]);
			var found : int = value.find(pat);
			if (found < 0) : return value;
			return value.substr(0, found) + rep + value.substr(found + pat.length());
		"match":
			if (argc < 1) : return null;
			var rx_obj : As3Data.As3RegExp = args[0] if args[0] is As3Data.As3RegExp else As3Data.As3RegExp.new(to_str(args[0]), "");
			if (rx_obj.is_global) :
				var all : Array[RegExMatch] = rx_obj.regex.search_all(value);
				if (all.is_empty()) : return null;
				var arr := As3Data.As3Array.new();
				for m : RegExMatch in all :
					arr.elements.append(m.get_string(0));
				return arr;
			return rx_obj.exec(value);
		"search":
			if (argc < 1) : return -1;
			var rx_obj : As3Data.As3RegExp = args[0] if args[0] is As3Data.As3RegExp else As3Data.As3RegExp.new(to_str(args[0]), "");
			var m : RegExMatch = rx_obj.regex.search(value);
			return m.get_start() if m != null else -1;
		"toString", "valueOf":
			return value;
	return UNDEFINED;
