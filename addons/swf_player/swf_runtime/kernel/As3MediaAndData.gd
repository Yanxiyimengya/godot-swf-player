@tool
class_name As3Data extends RefCounted;

## Flash collection, binary, media, XML, RegExp, and SharedObject built-in classes.

class As3Array extends As3Object:
	var elements : Array = [];
	var fixed : bool = false;
	var sparse : bool = true;

	func _init(initial : Array = [], is_fixed : bool = false, is_sparse : bool = true) -> void :
		elements = initial;
		fixed = is_fixed;
		sparse = is_sparse;

	func _as3_class_name() -> String :
		return "Array" if sparse else "__AS3__.vec.Vector";

	func _as3_is_type(type_name : String) -> bool :
		return type_name == "Array" || type_name == "__AS3__.vec.Vector" || type_name.begins_with("__AS3__.vec.Vector.") || super._as3_is_type(type_name);

	func _g_length() -> int :
		return elements.size();

	func _s_length(v : Variant) -> void :
		var req : int = maxi(0, As3Rt.i32(v));
		if (fixed && req != elements.size()) :
			return;
		var prev : int = elements.size();
		elements.resize(req);
		for i : int in range(prev, req) :
			elements[i] = As3Rt.UNDEFINED;

	func _g_fixed() -> bool :
		return fixed;

	func _s_fixed(v : Variant) -> void :
		fixed = As3Rt.truthy(v);

	func get_at(idx : int) -> Variant :
		if (idx < 0 || idx >= elements.size()) :
			return As3Rt.UNDEFINED;
		return elements[idx];

	func set_at(idx : int, val : Variant) -> void :
		if (idx < 0) :
			return;
		if (idx >= elements.size()) :
			if (!sparse) :
				return;
			while elements.size() <= idx :
				elements.append(As3Rt.UNDEFINED);
		_gc_write(val);
		elements[idx] = val;

	func _as3_get(key : Variant) -> Variant :
		if (key is int) :
			return get_at(key);
		if (key is float && is_finite(key) && key == floorf(key) && key >= 0.0) :
			return get_at(int(key));
		if (key is String) :
			if (key == "length") : return elements.size();
			if (key == "fixed") : return fixed;
			if (key.is_valid_int()) :
				var idx : int = int(key);
				if (idx >= 0) : return get_at(idx);
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		if (key is int) :
			set_at(key, val);
			return;
		if (key is float && is_finite(key) && key == floorf(key) && key >= 0.0) :
			set_at(int(key), val);
			return;
		if (key is String) :
			if (key == "length") : _s_length(val); return;
			if (key == "fixed") : fixed = As3Rt.truthy(val); return;
			if (key.is_valid_int()) :
				var idx : int = int(key);
				if (idx >= 0) : set_at(idx, val); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"push":
				if (!fixed) :
					_gc_write(args);
					elements.append_array(args);
				return elements.size();
			"pop":
				if (fixed || elements.is_empty()) :
					return As3Rt.UNDEFINED;
				return elements.pop_back();
			"shift":
				if (fixed || elements.is_empty()) :
					return As3Rt.UNDEFINED;
				return elements.pop_front();
			"unshift":
				if (!fixed) :
					_gc_write(args);
					for i : int in range(args.size() - 1, -1, -1) :
						elements.push_front(args[i]);
				return elements.size();
			"indexOf":
				if (args.is_empty()) : return -1;
				var start_i : int = As3Rt.i32(args[1]) if args.size() >= 2 else 0;
				if (start_i < 0) : start_i = maxi(0, elements.size() + start_i);
				for i : int in range(start_i, elements.size()) :
					if (As3Rt.eq(elements[i], args[0], true)) : return i;
				return -1;
			"lastIndexOf":
				if (args.is_empty()) : return -1;
				var start_i : int = As3Rt.i32(args[1]) if args.size() >= 2 else elements.size() - 1;
				if (start_i < 0) : start_i += elements.size();
				for i : int in range(mini(start_i, elements.size() - 1), -1, -1) :
					if (As3Rt.eq(elements[i], args[0], true)) : return i;
				return -1;
			"splice":
				if (args.is_empty() || fixed) : return As3Array.new();
				var start_i : int = As3Rt.i32(args[0]);
				start_i = clampi(elements.size() + start_i if start_i < 0 else start_i, 0, elements.size());
				var rem : int = clampi(As3Rt.i32(args[1]), 0, elements.size() - start_i) if args.size() >= 2 else elements.size() - start_i;
				var removed : Array = elements.slice(start_i, start_i + rem);
				var rep : Array = elements.slice(0, start_i);
				for i : int in range(2, args.size()) :
					_gc_write(args[i]);
					rep.append(args[i]);
				rep.append_array(elements.slice(start_i + rem));
				elements = rep;
				return As3Array.new(removed);
			"slice":
				var a : int = As3Rt.i32(args[0]) if args.size() >= 1 else 0;
				var b : int = As3Rt.i32(args[1]) if args.size() >= 2 else elements.size();
				if (a < 0) : a = maxi(0, elements.size() + a);
				if (b < 0) : b = maxi(0, elements.size() + b);
				return As3Array.new(elements.slice(a, b));
			"concat":
				var out : Array = elements.duplicate();
				for item : Variant in args :
					if (item is As3Array) :
						out.append_array(item.elements);
					else :
						out.append(item);
				return As3Array.new(out);
			"join":
				var sep : String = As3Rt.to_str(args[0]) if !args.is_empty() else ",";
				var parts := PackedStringArray();
				for item : Variant in elements :
					parts.append("" if item == null || (item is StringName && item == As3Rt.UNDEFINED) else As3Rt.to_str(item));
				return sep.join(parts);
			"reverse":
				elements.reverse();
				return self;
			"filter":
				var out := As3Array.new();
				if (args.is_empty() || !(args[0] is Callable)) : return out;
				var cb : Callable = args[0];
				var snap : Array = elements.duplicate();
				for i : int in range(snap.size()) :
					var item : Variant = snap[i];
					if (item is StringName && item == As3Rt.UNDEFINED) : continue;
					if (As3Rt.truthy(_invoke_array_cb(cb, item, i))) :
						out.elements.append(item);
				return out;
			"forEach":
				if (!args.is_empty() && args[0] is Callable) :
					var cb : Callable = args[0];
					var snap : Array = elements.duplicate();
					for i : int in range(snap.size()) :
						var item : Variant = snap[i];
						if (item is StringName && item == As3Rt.UNDEFINED) : continue;
						_invoke_array_cb(cb, item, i);
				return As3Rt.UNDEFINED;
			"map":
				var out := As3Array.new();
				if (args.is_empty() || !(args[0] is Callable)) : return out;
				var cb : Callable = args[0];
				var snap : Array = elements.duplicate();
				for i : int in range(snap.size()) :
					var item : Variant = snap[i];
					if (item is StringName && item == As3Rt.UNDEFINED) :
						out.elements.append(As3Rt.UNDEFINED);
					else :
						out.elements.append(_invoke_array_cb(cb, item, i));
				return out;
			"every":
				if (args.is_empty() || !(args[0] is Callable)) : return true;
				var cb : Callable = args[0];
				var snap : Array = elements.duplicate();
				for i : int in range(snap.size()) :
					var item : Variant = snap[i];
					if (item is StringName && item == As3Rt.UNDEFINED) : continue;
					if (!As3Rt.truthy(_invoke_array_cb(cb, item, i))) : return false;
				return true;
			"some":
				if (args.is_empty() || !(args[0] is Callable)) : return false;
				var cb : Callable = args[0];
				var snap : Array = elements.duplicate();
				for i : int in range(snap.size()) :
					var item : Variant = snap[i];
					if (item is StringName && item == As3Rt.UNDEFINED) : continue;
					if (As3Rt.truthy(_invoke_array_cb(cb, item, i))) : return true;
				return false;
			"sort":
				if (!args.is_empty() && args[0] is Callable) :
					var cmp : Callable = args[0];
					elements.sort_custom(func(a : Variant, b : Variant) -> bool : return As3Rt.num(cmp.call(a, b)) < 0.0);
				else :
					var flags : int = As3Rt.i32(args[0]) if !args.is_empty() else 0;
					var numeric : bool = (flags & 16) != 0;
					var desc : bool = (flags & 2) != 0;
					var ci : bool = (flags & 1) != 0;
					elements.sort_custom(func(a : Variant, b : Variant) -> bool :
						var lt_v : bool;
						if (numeric) :
							lt_v = As3Rt.num(a) < As3Rt.num(b);
						elif (ci) :
							lt_v = As3Rt.to_str(a).to_lower() < As3Rt.to_str(b).to_lower();
						else :
							lt_v = As3Rt.to_str(a) < As3Rt.to_str(b);
						return !lt_v if desc else lt_v);
				return self;
			"sortOn":
				if (args.is_empty()) : return self;
				var fname : String = As3Rt.to_str(args[0]);
				var flags : int = As3Rt.i32(args[1]) if args.size() >= 2 else 0;
				var numeric : bool = (flags & 16) != 0;
				var desc : bool = (flags & 2) != 0;
				var ci : bool = (flags & 1) != 0;
				elements.sort_custom(func(a : Variant, b : Variant) -> bool :
					var va : Variant = As3Rt.getp(a, fname);
					var vb : Variant = As3Rt.getp(b, fname);
					var lt_v : bool;
					if (numeric) :
						lt_v = As3Rt.num(va) < As3Rt.num(vb);
					elif (ci) :
						lt_v = As3Rt.to_str(va).to_lower() < As3Rt.to_str(vb).to_lower();
					else :
						lt_v = As3Rt.to_str(va) < As3Rt.to_str(vb);
					return !lt_v if desc else lt_v);
				return self;
			"toString", "toLocaleString":
				return _as3_call("join", [","]);
		return super._as3_call(method_name, args);

	func _invoke_array_cb(cb : Callable, item : Variant, idx : int) -> Variant :
		var n : int = cb.get_argument_count();
		if (n == 0) : return cb.call();
		if (n == 1) : return cb.call(item);
		if (n == 2) : return cb.call(item, idx);
		return cb.call(item, idx, self);

	func m_push(a : Variant = As3Rt.UNDEFINED) -> int :
		if (!fixed) :
			_gc_write(a);
			elements.append(a);
		return elements.size();

	func m_pop() -> Variant :
		return elements.pop_back() if !fixed && !elements.is_empty() else As3Rt.UNDEFINED;

	func m_indexOf(val : Variant, from_idx : int = 0) -> int :
		var start_i : int = maxi(0, elements.size() + from_idx) if from_idx < 0 else from_idx;
		for i : int in range(start_i, elements.size()) :
			if (As3Rt.eq(elements[i], val, true)) : return i;
		return -1;

	func m_lastIndexOf(val : Variant, from_idx : int = 2147483647) -> int :
		var n : int = elements.size();
		if (n == 0) : return -1;
		var start_i : int = mini(from_idx, n - 1) if from_idx >= 0 else n + from_idx;
		for i : int in range(start_i, -1, -1) :
			if (As3Rt.eq(elements[i], val, true)) : return i;
		return -1;

	func m_shift() -> Variant :
		return elements.pop_front() if !fixed && !elements.is_empty() else As3Rt.UNDEFINED;

	func m_unshift(a : Variant = As3Rt.UNDEFINED) -> int :
		if (!fixed) :
			_gc_write(a);
			elements.push_front(a);
		return elements.size();

	func m_splice(start_i : int, del_count : int = 2147483647) -> As3Array :
		if (fixed) : return As3Array.new();
		var n : int = elements.size();
		var s : int = clampi(n + start_i if start_i < 0 else start_i, 0, n);
		var rem : int = clampi(del_count, 0, n - s);
		if (rem == 0) : return As3Array.new();
		if (rem == 1) :
			var item : Variant = elements[s];
			elements.remove_at(s);
			return As3Array.new([item]);
		var removed : Array = elements.slice(s, s + rem);
		var rep : Array = elements.slice(0, s);
		rep.append_array(elements.slice(s + rem));
		elements = rep;
		return As3Array.new(removed);

	func m_slice(start_i : int = 0, end_i : int = 2147483647) -> As3Array :
		var n : int = elements.size();
		var a : int = maxi(0, n + start_i) if start_i < 0 else start_i;
		var b : int = maxi(0, n + end_i) if end_i < 0 else mini(end_i, n);
		return As3Array.new(elements.slice(a, b));

	func m_reverse() -> As3Array :
		elements.reverse();
		return self;

	func m_join(sep : String = ",") -> String :
		var parts := PackedStringArray();
		for item : Variant in elements :
			parts.append("" if item == null || (item is StringName && item == As3Rt.UNDEFINED) else As3Rt.to_str(item));
		return sep.join(parts);

	func _as3_enum_keys() -> Array :
		var out : Array = [];
		for i : int in range(elements.size()) :
			if (!(elements[i] is StringName && elements[i] == As3Rt.UNDEFINED)) :
				out.append(i);
		return out;

	func _as3_enum_values() -> Array :
		var out : Array = [];
		for v : Variant in elements :
			if (!(v is StringName && v == As3Rt.UNDEFINED)) :
				out.append(v);
		return out;


class As3Dictionary extends As3Object:
	var entries : Dictionary = {};
	var weak_keys : bool = false;
	var _weak_refs : Dictionary = {}; # instance_id -> WeakRef

	func _init(weak : bool = false) -> void :
		weak_keys = weak;

	func _as3_class_name() -> String :
		return "flash.utils.Dictionary";

	func _key_of(key : Variant) -> Variant :
		if (weak_keys && key is Object) :
			var id : int = (key as Object).get_instance_id();
			_weak_refs[id] = weakref(key);
			return id;
		return key;

	func _as3_get(key : Variant) -> Variant :
		if (weak_keys && key is Object) :
			var id : int = (key as Object).get_instance_id();
			return entries.get(id, As3Rt.UNDEFINED);
		return entries.get(key, As3Rt.UNDEFINED);

	func _as3_set(key : Variant, val : Variant) -> void :
		if (!weak_keys || !(key is Object)) :
			_gc_write(key);
			_gc_write(val);
		entries[_key_of(key)] = val;

	func _as3_has(key : Variant) -> bool :
		if (weak_keys && key is Object) :
			return entries.has((key as Object).get_instance_id());
		return entries.has(key);

	func _as3_delete(key : Variant) -> bool :
		if (weak_keys && key is Object) :
			var id : int = (key as Object).get_instance_id();
			entries.erase(id);
			_weak_refs.erase(id);
			return true;
		entries.erase(key);
		return true;

	func _as3_enum_keys() -> Array :
		if (!weak_keys) :
			return entries.keys();
		var out : Array = [];
		for k : Variant in entries.keys() :
			if (_weak_refs.has(k)) :
				var obj : Variant = (_weak_refs[k] as WeakRef).get_ref();
				if (obj != null) :
					out.append(obj);
				else :
					entries.erase(k);
					_weak_refs.erase(k);
			else :
				out.append(k);
		return out;

	func _as3_enum_values() -> Array :
		var out : Array = [];
		for k : Variant in _as3_enum_keys() :
			out.append(_as3_get(k));
		return out;


class As3ByteArray extends As3Object:
	var data : PackedByteArray = PackedByteArray();
	var f_position : int = 0;
	var f_endian : String = "bigEndian";
	var f_objectEncoding : int = 3;
	var _obj_queue : Array = [];

	func _init(initial : PackedByteArray = PackedByteArray()) -> void :
		data = initial;

	func _as3_class_name() -> String :
		return "flash.utils.ByteArray";

	func _is_le() -> bool :
		return f_endian == "littleEndian";

	func _as3_get(key : Variant) -> Variant :
		if (key is int) :
			return data[key] if key >= 0 && key < data.size() else 0;
		if (key is float && is_finite(key) && key == floorf(key) && key >= 0.0) :
			var idx : int = int(key);
			return data[idx] if idx >= 0 && idx < data.size() else 0;
		match key :
			"length": return data.size();
			"position": return f_position;
			"bytesAvailable": return maxi(0, data.size() - f_position);
			"endian": return f_endian;
			"objectEncoding": return f_objectEncoding;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		if (key is int || (key is float && is_finite(key) && key == floorf(key) && key >= 0.0)) :
			var idx : int = int(key);
			if (idx >= 0) :
				if (idx >= data.size()) : data.resize(idx + 1);
				data[idx] = As3Rt.i32(val) & 255;
			return;
		match key :
			"length": _s_length(val); return;
			"position": f_position = maxi(0, As3Rt.i32(val)); return;
			"endian":
				var e : String = As3Rt.to_str(val);
				if (e == "bigEndian" || e == "littleEndian") :
					f_endian = e;
				return;
			"objectEncoding": f_objectEncoding = As3Rt.u32(val); return;
		super._as3_set(key, val);

	func m_writeObject(val : Variant) -> void :
		var copy : Variant = _clone_amf(val, 0);
		_gc_write(copy);
		_obj_queue.append(copy);

	func m_readObject() -> Variant :
		return _obj_queue.pop_front() if !_obj_queue.is_empty() else null;

	static func _clone_amf(val : Variant, depth : int) -> Variant :
		if (depth > 16 || val == null || val is bool || val is int || val is float || val is String || val is StringName) :
			return val;
		if (val is As3Array) :
			var out := As3Array.new([], val.fixed, val.sparse);
			for item : Variant in val.elements :
				out.elements.append(_clone_amf(item, depth + 1));
			return out;
		if (val is As3Object) :
			var obj := As3Object.new();
			if (val._dyn != null) :
				obj._dyn = {};
				for k : Variant in val._dyn :
					obj._dyn[k] = _clone_amf(val._dyn[k], depth + 1);
			return obj;
		return val;

	func _g_length() -> int : return data.size();
	func _s_length(v : Variant) -> void :
		data.resize(maxi(0, As3Rt.i32(v)));
		f_position = mini(f_position, data.size());

	func _g_bytesAvailable() -> int :
		return maxi(0, data.size() - f_position);

	func m_clear() -> void :
		data.clear();
		f_position = 0;

	func m_uncompress(algorithm : Variant = "zlib") -> void :
		var alg : String = As3Rt.to_str(algorithm);
		var mode : int = FileAccess.COMPRESSION_DEFLATE;
		if (alg == "gzip") :
			mode = FileAccess.COMPRESSION_GZIP;
		var out : PackedByteArray = data.decompress_dynamic(16777216, mode);
		if (!out.is_empty()) :
			data = out;
			f_position = 0;

	func m_compress(algorithm : Variant = "zlib") -> void :
		var alg : String = As3Rt.to_str(algorithm);
		var mode : int = FileAccess.COMPRESSION_GZIP if alg == "gzip" else FileAccess.COMPRESSION_DEFLATE;
		data = data.compress(mode);
		f_position = data.size();

	func m_deflate() -> void :
		m_compress("deflate");

	func m_inflate() -> void :
		m_uncompress("deflate");

	func _ensure_write(count : int) -> void :
		if (f_position + count > data.size()) :
			data.resize(f_position + count);

	func m_readUTFBytes(length : Variant) -> String :
		var count : int = clampi(As3Rt.i32(length), 0, data.size() - f_position);
		var slice : PackedByteArray = data.slice(f_position, f_position + count);
		f_position += count;
		return As3Domain._decode_flash_utf8(slice);

	func m_readMultiByte(length : Variant, _charset : Variant = "utf-8") -> String :
		return m_readUTFBytes(length);

	func m_writeUTFBytes(text : Variant) -> void :
		var bytes : PackedByteArray = As3Rt.to_str(text).to_utf8_buffer();
		_ensure_write(bytes.size());
		for i : int in range(bytes.size()) :
			data[f_position + i] = bytes[i];
		f_position += bytes.size();

	func m_writeMultiByte(text : Variant, _charset : Variant = "utf-8") -> void :
		m_writeUTFBytes(text);

	func m_writeUTF(text : Variant) -> void :
		var bytes : PackedByteArray = As3Rt.to_str(text).to_utf8_buffer();
		m_writeShort(bytes.size());
		_ensure_write(bytes.size());
		for i : int in range(bytes.size()) :
			data[f_position + i] = bytes[i];
		f_position += bytes.size();

	func m_readUnsignedByte() -> int :
		if (f_position >= data.size()) : return 0;
		var b : int = data[f_position];
		f_position += 1;
		return b;

	func m_readByte() -> int :
		var b : int = m_readUnsignedByte();
		return b - 256 if b >= 128 else b;

	func m_readBoolean() -> bool :
		return m_readUnsignedByte() != 0;

	func m_writeByte(v : Variant) -> void :
		_ensure_write(1);
		data[f_position] = As3Rt.i32(v) & 255;
		f_position += 1;

	func m_writeBoolean(v : Variant) -> void :
		m_writeByte(1 if As3Rt.truthy(v) else 0);

	func m_readUnsignedShort() -> int :
		if (f_position + 2 > data.size()) : return 0;
		var v : int;
		if (_is_le()) :
			v = data[f_position] | (data[f_position + 1] << 8);
		else :
			v = (data[f_position] << 8) | data[f_position + 1];
		f_position += 2;
		return v;

	func m_readShort() -> int :
		var v : int = m_readUnsignedShort();
		return v - 65536 if v >= 32768 else v;

	func m_writeShort(v : Variant) -> void :
		var iv : int = As3Rt.i32(v);
		_ensure_write(2);
		if (_is_le()) :
			data[f_position] = iv & 255;
			data[f_position + 1] = (iv >> 8) & 255;
		else :
			data[f_position] = (iv >> 8) & 255;
			data[f_position + 1] = iv & 255;
		f_position += 2;

	func m_readUTF() -> String :
		var length : int = m_readUnsignedShort();
		return m_readUTFBytes(length);

	func m_readUnsignedInt() -> int :
		if (f_position + 4 > data.size()) : return 0;
		var v : int;
		if (_is_le()) :
			v = data[f_position] | (data[f_position + 1] << 8) | (data[f_position + 2] << 16) | (data[f_position + 3] << 24);
		else :
			v = (data[f_position] << 24) | (data[f_position + 1] << 16) | (data[f_position + 2] << 8) | data[f_position + 3];
		f_position += 4;
		return v & 0xffffffff;

	func m_readInt() -> int :
		return As3Rt.i32_int(m_readUnsignedInt());

	func m_writeInt(v : Variant) -> void :
		var iv : int = As3Rt.i32(v);
		_ensure_write(4);
		if (_is_le()) :
			data[f_position] = iv & 255;
			data[f_position + 1] = (iv >> 8) & 255;
			data[f_position + 2] = (iv >> 16) & 255;
			data[f_position + 3] = (iv >> 24) & 255;
		else :
			data[f_position] = (iv >> 24) & 255;
			data[f_position + 1] = (iv >> 16) & 255;
			data[f_position + 2] = (iv >> 8) & 255;
			data[f_position + 3] = iv & 255;
		f_position += 4;

	func m_writeUnsignedInt(v : Variant) -> void :
		m_writeInt(As3Rt.u32(v));

	func m_readFloat() -> float :
		if (f_position + 4 > data.size()) : return 0.0;
		var buf : PackedByteArray;
		if (_is_le()) :
			buf = PackedByteArray([data[f_position], data[f_position + 1], data[f_position + 2], data[f_position + 3]]);
		else :
			buf = PackedByteArray([data[f_position + 3], data[f_position + 2], data[f_position + 1], data[f_position]]);
		f_position += 4;
		return buf.decode_float(0);

	func m_writeFloat(v : Variant) -> void :
		var buf := PackedByteArray();
		buf.resize(4);
		buf.encode_float(0, As3Rt.num(v));
		_ensure_write(4);
		if (_is_le()) :
			for i : int in range(4) : data[f_position + i] = buf[i];
		else :
			for i : int in range(4) : data[f_position + i] = buf[3 - i];
		f_position += 4;

	func m_readDouble() -> float :
		if (f_position + 8 > data.size()) : return 0.0;
		var buf : PackedByteArray;
		if (_is_le()) :
			buf = data.slice(f_position, f_position + 8);
		else :
			buf = PackedByteArray([
				data[f_position + 7], data[f_position + 6], data[f_position + 5], data[f_position + 4],
				data[f_position + 3], data[f_position + 2], data[f_position + 1], data[f_position]
			]);
		f_position += 8;
		return buf.decode_double(0);

	func m_writeDouble(v : Variant) -> void :
		var buf := PackedByteArray();
		buf.resize(8);
		buf.encode_double(0, As3Rt.num(v));
		_ensure_write(8);
		if (_is_le()) :
			for i : int in range(8) : data[f_position + i] = buf[i];
		else :
			for i : int in range(8) : data[f_position + i] = buf[7 - i];
		f_position += 8;

	func m_readBytes(dst : Variant, offset : int = 0, length : int = 0) -> void :
		if (!(dst is As3ByteArray)) : return;
		var target : As3ByteArray = dst;
		var avail : int = maxi(0, data.size() - f_position);
		var count : int = avail if length == 0 else mini(maxi(0, length), avail);
		var off : int = maxi(0, offset);
		if (off + count > target.data.size()) :
			target.data.resize(off + count);
		for i : int in range(count) :
			target.data[off + i] = data[f_position + i];
		f_position += count;

	func m_writeBytes(src : Variant, offset : int = 0, length : int = 0) -> void :
		if (!(src is As3ByteArray)) : return;
		var source : As3ByteArray = src;
		var off : int = clampi(offset, 0, source.data.size());
		var avail : int = source.data.size() - off;
		var count : int = avail if length == 0 else mini(maxi(0, length), avail);
		_ensure_write(count);
		for i : int in range(count) :
			data[f_position + i] = source.data[off + i];
		f_position += count;

	func m_toString() -> String :
		return As3Domain._decode_flash_utf8(data);

	func _as3_to_string() -> String :
		return As3Domain._decode_flash_utf8(data);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"clear": m_clear(); return null;
			"compress": m_compress(args[0] if args.size() > 0 else "zlib"); return null;
			"uncompress": m_uncompress(args[0] if args.size() > 0 else "zlib"); return null;
			"deflate": m_deflate(); return null;
			"inflate": m_inflate(); return null;
			"readBoolean": return m_readBoolean();
			"readByte": return m_readByte();
			"readUnsignedByte": return m_readUnsignedByte();
			"readShort": return m_readShort();
			"readUnsignedShort": return m_readUnsignedShort();
			"readInt": return m_readInt();
			"readUnsignedInt": return m_readUnsignedInt();
			"readFloat": return m_readFloat();
			"readDouble": return m_readDouble();
			"readUTF": return m_readUTF();
			"readUTFBytes": return m_readUTFBytes(args[0]);
			"readMultiByte": return m_readMultiByte(args[0], args[1] if args.size() > 1 else "utf-8");
			"readBytes":
				m_readBytes(args[0], As3Rt.u32(args[1]) if args.size() > 1 else 0, As3Rt.u32(args[2]) if args.size() > 2 else 0);
				return null;
			"readObject": return m_readObject();
			"writeBoolean": m_writeBoolean(args[0]); return null;
			"writeByte": m_writeByte(args[0]); return null;
			"writeShort": m_writeShort(args[0]); return null;
			"writeInt": m_writeInt(args[0]); return null;
			"writeUnsignedInt": m_writeUnsignedInt(args[0]); return null;
			"writeFloat": m_writeFloat(args[0]); return null;
			"writeDouble": m_writeDouble(args[0]); return null;
			"writeUTF": m_writeUTF(args[0]); return null;
			"writeUTFBytes": m_writeUTFBytes(args[0]); return null;
			"writeMultiByte": m_writeMultiByte(args[0], args[1] if args.size() > 1 else "utf-8"); return null;
			"writeBytes":
				m_writeBytes(args[0], As3Rt.u32(args[1]) if args.size() > 1 else 0, As3Rt.u32(args[2]) if args.size() > 2 else 0);
				return null;
			"writeObject": m_writeObject(args[0]); return null;
			"toString": return m_toString();
		return super._as3_call(method_name, args);


class As3URLRequest extends As3Object:
	var f_url : String = "";

	func _init(url : String = "") -> void :
		f_url = url;

	func _as3_class_name() -> String :
		return "flash.net.URLRequest";


class As3SoundTransform extends As3Object:
	var f_volume : float = 1.0;
	var f_pan : float = 0.0;

	func _init(vol : float = 1.0, pan : float = 0.0) -> void :
		f_volume = vol;
		f_pan = pan;

	func _as3_class_name() -> String :
		return "flash.media.SoundTransform";


class As3SoundChannel extends As3Object:
	var domain : Variant;
	var channel_id : int = 0;
	var f_position : float = 0.0;
	var f_soundTransform : As3SoundTransform = As3SoundTransform.new();
	var _listeners : Dictionary = {};
	var _attached : bool = false;
	var _should_stop : bool = false;
	var _duration_ms : float = 0.0;
	var _last_volume : float = -2.0;
	var _last_pan : float = -2.0;

	func _init(dom : Variant = null, cid : int = 0) -> void :
		domain = dom;
		channel_id = cid;
		_attached = cid > 0;

	func _as3_class_name() -> String :
		return "flash.media.SoundChannel";

	## Binds this channel to a started sound instance (used for plays queued
	## while the sound was still loading).
	func _attach(cid : int, duration_ms : float) -> void :
		channel_id = cid;
		_attached = true;
		_duration_ms = duration_ms;
		if (_should_stop) :
			domain.queue_audio_stop(cid);
			return;
		if (f_soundTransform != null) :
			domain.queue_audio_transform(cid, f_soundTransform.f_volume, f_soundTransform.f_pan);
			_last_volume = f_soundTransform.f_volume;
			_last_pan = f_soundTransform.f_pan;

	## Some Flash code mutates `channel.soundTransform.volume` in place instead of
	## assigning a new SoundTransform. Poll the stored transform so those changes
	## still reach the mixer.
	func _sync_audio_transform() -> void :
		if (!_attached || domain == null || f_soundTransform == null) :
			return;
		var volume : float = f_soundTransform.f_volume;
		var pan : float = f_soundTransform.f_pan;
		if (is_equal_approx(volume, _last_volume) && is_equal_approx(pan, _last_pan)) :
			return;
		_last_volume = volume;
		_last_pan = pan;
		domain.queue_audio_transform(channel_id, volume, pan);

	func _set_complete_position() -> void :
		f_position = maxf(f_position, _duration_ms);

	func m_stop() -> void :
		if (domain == null) : return;
		if (_attached) :
			domain.queue_audio_stop(channel_id);
			domain.unregister_audio_channel(channel_id);
		else :
			_should_stop = true;

	func _g_position() -> float :
		if (domain != null && _attached && domain._audio_positions.has(channel_id)) :
			f_position = float(domain._audio_positions[channel_id]);
		return f_position;

	func _g_leftPeak() -> float : return 0.0;
	func _g_rightPeak() -> float : return 0.0;

	func _g_soundTransform() -> As3SoundTransform :
		if (As3Object.trace_audio) :
			print("ATRACE st-get ch=", channel_id);
		# Return a fresh copy (Flash/Ruffle semantics) so mutating the returned
		# SoundTransform never aliases an internal or shared SoundTransform.
		if (f_soundTransform != null) :
			return As3SoundTransform.new(f_soundTransform.f_volume, f_soundTransform.f_pan);
		return As3SoundTransform.new();

	func _s_soundTransform(value : Variant) -> void :
		if (value is As3SoundTransform) :
			f_soundTransform = As3SoundTransform.new(value.f_volume, value.f_pan);
			_last_volume = value.f_volume;
			_last_pan = value.f_pan;
			if (domain != null && _attached) :
				domain.queue_audio_transform(channel_id, value.f_volume, value.f_pan);

	func m_addEventListener(type : Variant, listener : Variant, _uc : Variant = false, _p : Variant = 0, _w : Variant = false) -> void :
		if (!(listener is Callable)) : return;
		var t : String = As3Rt.to_str(type);
		var list : Array = _listeners.get(t, []);
		if (!list.has(listener)) :
			_gc_write(listener);
			list.append(listener);
			_listeners[t] = list;

	func m_removeEventListener(type : Variant, listener : Variant, _uc : Variant = false) -> void :
		var t : String = As3Rt.to_str(type);
		if (_listeners.has(t)) :
			(_listeners[t] as Array).erase(listener);

	func m_dispatchEvent(event : Variant) -> void :
		if (event == null) : return;
		var type : String = As3Rt.to_str(event.f_type);
		var list : Array = _listeners.get(type, []);
		for listener : Variant in list.duplicate() :
			if (listener is Callable) :
				listener.call(event);


class As3RegExp extends As3Object:
	var regex : RegEx = RegEx.new();
	var is_global : bool = false;
	var f_lastIndex : int = 0;

	func _init(pattern : String = "", flags : String = "") -> void :
		is_global = flags.contains("g");
		var prefix : String = "";
		if (flags.contains("i")) : prefix += "i";
		if (flags.contains("m")) : prefix += "m";
		if (flags.contains("s")) : prefix += "s";
		regex.compile(("(?%s)" % prefix if !prefix.is_empty() else "") + pattern);

	func _as3_class_name() -> String :
		return "RegExp";

	func m_test(subject : Variant) -> bool :
		var s : String = As3Rt.to_str(subject);
		var off : int = clampi(f_lastIndex, 0, s.length()) if is_global else 0;
		var m : RegExMatch = regex.search(s, off);
		if (is_global) :
			f_lastIndex = m.get_end() if m != null else 0;
		return m != null;

	func exec(subject : Variant) -> Variant :
		var s : String = As3Rt.to_str(subject);
		var off : int = clampi(f_lastIndex, 0, s.length()) if is_global else 0;
		var m : RegExMatch = regex.search(s, off);
		if (is_global) :
			f_lastIndex = m.get_end() if m != null else 0;
		if (m == null) :
			return null;
		var arr := As3Array.new();
		for i : int in range(m.get_group_count() + 1) :
			arr.elements.append(m.get_string(i));
		arr._as3_set("index", m.get_start());
		arr._as3_set("input", s);
		return arr;

	func m_exec(subject : Variant) -> Variant :
		return exec(subject);


class As3XML extends As3Object:
	var tag : String = "";
	var attrs : Dictionary = {};
	var children : Array = [];
	var text_value : String = "";

	func _init(source : Variant = "") -> void :
		if (source is String && !source.is_empty()) :
			_parse_str(source);
		elif (source is As3XML) :
			tag = source.tag; attrs = source.attrs.duplicate(); children = source.children.duplicate(); text_value = source.text_value;

	func _as3_class_name() -> String :
		return "XML";

	func _parse_str(xml_text : String) -> void :
		var parser := XMLParser.new();
		if (parser.open_buffer(xml_text.to_utf8_buffer()) != OK) :
			text_value = xml_text;
			return;
		var stack : Array[As3XML] = [];
		var top_nodes : Array[As3XML] = [];
		while parser.read() == OK :
			var t : int = parser.get_node_type();
			if (t == XMLParser.NODE_ELEMENT) :
				var node := As3XML.new();
				node.tag = parser.get_node_name();
				for i : int in range(parser.get_attribute_count()) :
					node.attrs[parser.get_attribute_name(i)] = parser.get_attribute_value(i);
				if (stack.is_empty()) :
					top_nodes.append(node);
				else :
					stack.back().children.append(node);
				if (!parser.is_empty()) :
					stack.append(node);
			elif (t == XMLParser.NODE_TEXT || t == XMLParser.NODE_CDATA) :
				if (!stack.is_empty()) :
					var txt : String = parser.get_node_data();
					if (!txt.strip_edges().is_empty()) :
						stack.back().text_value += txt;
			elif (t == XMLParser.NODE_ELEMENT_END && !stack.is_empty()) :
				stack.pop_back();
		if (top_nodes.size() == 1) :
			var root_node : As3XML = top_nodes[0];
			tag = root_node.tag;
			attrs = root_node.attrs;
			children = root_node.children;
			text_value = root_node.text_value;
		elif (top_nodes.size() > 1) :
			tag = "";
			children = top_nodes;

	func _as3_to_string() -> String :
		return text_value;

	func _as3_value_of() -> Variant :
		return _as3_to_string();

	func _as3_enum_keys() -> Array :
		return [0];

	func _as3_enum_values() -> Array :
		return [self];

	func _as3_call(method_name : String, args : Array) -> Variant :
		var res : Variant = super._as3_call(method_name, args);
		if (!(res is StringName && res == As3Rt.UNDEFINED)) :
			return res;
		return As3Rt.str_method(_as3_to_string(), method_name, args);

	func m_length() -> int :
		return 1;

	func m_name() -> String :
		return tag;

	func m_localName() -> String :
		return tag;

	func m_text() -> As3XMLList :
		var out := As3XMLList.new();
		if (!text_value.is_empty()) :
			var n := As3XML.new();
			n.text_value = text_value;
			out.items.append(n);
		return out;

	func m_elements(name : Variant = "*") -> As3XMLList :
		var k : String = As3Rt.to_str(name);
		var out := As3XMLList.new();
		for c : As3XML in children :
			if (k == "*" || c.tag == k) :
				out.items.append(c);
		return out;

	func m_attribute(name : Variant) -> As3XMLList :
		var k : String = As3Rt.to_str(name);
		var out := As3XMLList.new();
		if (attrs.has(k)) :
			var n := As3XML.new();
			n.text_value = str(attrs[k]);
			out.items.append(n);
		return out;

	func m_children() -> As3XMLList :
		return As3XMLList.new(children.duplicate());

	func m_toXMLString() -> String :
		return _as3_to_string();

	func _as3_get(key : Variant) -> Variant :
		var k : String = As3Rt.to_str(key);
		if (k.begins_with("@")) :
			return m_attribute(k.substr(1));
		var out := As3XMLList.new();
		for c : As3XML in children :
			if (k == "*" || c.tag == k) :
				out.items.append(c);
		return out;


class As3XMLList extends As3Object:
	var items : Array = [];

	func _init(initial : Array = []) -> void :
		items = initial;

	func _as3_class_name() -> String :
		return "XMLList";

	func m_length() -> int :
		return items.size();

	func m_children() -> As3XMLList :
		var out := As3XMLList.new();
		for it : Variant in items :
			if (it is As3XML) :
				out.items.append_array(it.children);
		return out;

	func m_elements(name : Variant = "*") -> As3XMLList :
		var out := As3XMLList.new();
		for it : Variant in items :
			if (it is As3XML) :
				out.items.append_array(it.m_elements(name).items);
		return out;

	func m_attribute(name : Variant) -> As3XMLList :
		var out := As3XMLList.new();
		for it : Variant in items :
			if (it is As3XML) :
				out.items.append_array(it.m_attribute(name).items);
		return out;

	func m_text() -> As3XMLList :
		var out := As3XMLList.new();
		for it : Variant in items :
			if (it is As3XML) :
				out.items.append_array(it.m_text().items);
		return out;

	func _as3_to_string() -> String :
		if (items.size() == 1) :
			return As3Rt.to_str(items[0]);
		var parts := PackedStringArray();
		for it : Variant in items :
			parts.append(As3Rt.to_str(it));
		return "".join(parts);

	func _as3_value_of() -> Variant :
		return _as3_to_string();

	func _as3_call(method_name : String, args : Array) -> Variant :
		var res : Variant = super._as3_call(method_name, args);
		if (!(res is StringName && res == As3Rt.UNDEFINED)) :
			return res;
		return As3Rt.str_method(_as3_to_string(), method_name, args);

	func _as3_get(key : Variant) -> Variant :
		if (key is int || (key is String && key.is_valid_int())) :
			var idx : int = int(key);
			return items[idx] if idx >= 0 && idx < items.size() else As3Rt.UNDEFINED;
		var out := As3XMLList.new();
		for it : As3XML in items :
			var sub : Variant = it._as3_get(key);
			if (sub is As3XMLList) :
				out.items.append_array(sub.items);
		return out;

	func _as3_enum_keys() -> Array :
		return range(items.size());

	func _as3_enum_values() -> Array :
		return items;


class As3Error extends As3Object:
	var f_message : String = "";
	var f_name : String = "Error";
	var f_errorID : int = 0;

	func _init(msg : Variant = "", id : int = 0) -> void :
		f_message = As3Rt.to_str(msg);
		f_errorID = id;

	func _as3_class_name() -> String :
		return "Error";

	func _as3_to_string() -> String :
		return "%s: %s" % [f_name, f_message] if !f_message.is_empty() else f_name;


## Top-level Date — mirrors Ruffle's avm2/globals/date.rs.
class As3Date extends As3Object:
	var _ms : float = 0.0;

	func _init(args : Array = []) -> void :
		if (args.is_empty()) :
			_ms = Time.get_unix_time_from_system() * 1000.0;
		elif (args.size() == 1) :
			if (args[0] is String) :
				_ms = As3Date.s_parse(args[0]);
			else :
				_ms = As3Rt.num(args[0]);
		else :
			var y : int = As3Rt.i32(args[0]);
			if (y >= 0 && y <= 99) :
				y += 1900;
			var m : int = As3Rt.i32(args[1]) + 1;
			var d : int = As3Rt.i32(args[2]) if args.size() > 2 else 1;
			var h : int = As3Rt.i32(args[3]) if args.size() > 3 else 0;
			var mi : int = As3Rt.i32(args[4]) if args.size() > 4 else 0;
			var s : int = As3Rt.i32(args[5]) if args.size() > 5 else 0;
			var ms : float = As3Rt.num(args[6]) if args.size() > 6 else 0.0;
			var dt := {"year": y, "month": clampi(m, 1, 12), "day": clampi(d, 1, 31),
				"hour": clampi(h, 0, 23), "minute": clampi(mi, 0, 59), "second": clampi(s, 0, 59)};
			var tz_bias_min : int = int(Time.get_time_zone_from_system().get("bias", 0));
			_ms = (float(Time.get_unix_time_from_datetime_dict(dt)) - float(tz_bias_min * 60)) * 1000.0 + ms;

	func _as3_class_name() -> String :
		return "Date";

	func _gc_can_cycle() -> bool :
		return false;

	static func s_now() -> float :
		return Time.get_unix_time_from_system() * 1000.0;

	static func s_UTC(args : Array) -> float :
		if (args.size() < 2) :
			return NAN;
		var y : int = As3Rt.i32(args[0]);
		if (y >= 0 && y <= 99) :
			y += 1900;
		var m : int = As3Rt.i32(args[1]) + 1;
		var d : int = As3Rt.i32(args[2]) if args.size() > 2 else 1;
		var h : int = As3Rt.i32(args[3]) if args.size() > 3 else 0;
		var mi : int = As3Rt.i32(args[4]) if args.size() > 4 else 0;
		var s : int = As3Rt.i32(args[5]) if args.size() > 5 else 0;
		var ms : float = As3Rt.num(args[6]) if args.size() > 6 else 0.0;
		var dt := {"year": y, "month": clampi(m, 1, 12), "day": clampi(d, 1, 31),
			"hour": clampi(h, 0, 23), "minute": clampi(mi, 0, 59), "second": clampi(s, 0, 59)};
		return float(Time.get_unix_time_from_datetime_dict(dt)) * 1000.0 + ms;

	static func s_parse(s : String) -> float :
		var unix : int = Time.get_unix_time_from_datetime_string(s.strip_edges());
		return float(unix) * 1000.0 if unix != 0 else NAN;

	func _utc_dict() -> Dictionary :
		return Time.get_datetime_dict_from_unix_time(int(floor(_ms / 1000.0)));

	func _local_dict() -> Dictionary :
		var tz_bias_min : int = int(Time.get_time_zone_from_system().get("bias", 0));
		return Time.get_datetime_dict_from_unix_time(int(floor(_ms / 1000.0)) + tz_bias_min * 60);

	func m_getTime() -> float : return _ms;
	func m_setTime(v : float) -> float : _ms = v; return _ms;
	func m_getTimezoneOffset() -> float :
		return float(-int(Time.get_time_zone_from_system().get("bias", 0)));

	func _as3_value_of() -> Variant : return _ms;
	func _as3_to_string() -> String :
		if (is_nan(_ms)) : return "Invalid Date";
		return Time.get_datetime_string_from_unix_time(int(floor(_ms / 1000.0)), true);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"getTime", "valueOf": return _ms;
			"setTime": return m_setTime(As3Rt.num(args[0]) if args.size() > 0 else NAN);
			"getTimezoneOffset": return m_getTimezoneOffset();
			"getFullYear": return int(_local_dict().year);
			"getMonth": return int(_local_dict().month) - 1;
			"getDate": return int(_local_dict().day);
			"getDay": return int(_local_dict().weekday);
			"getHours": return int(_local_dict().hour);
			"getMinutes": return int(_local_dict().minute);
			"getSeconds": return int(_local_dict().second);
			"getMilliseconds": return posmod(int(floor(_ms)), 1000);
			"getUTCFullYear": return int(_utc_dict().year);
			"getUTCMonth": return int(_utc_dict().month) - 1;
			"getUTCDate": return int(_utc_dict().day);
			"getUTCDay": return int(_utc_dict().weekday);
			"getUTCHours": return int(_utc_dict().hour);
			"getUTCMinutes": return int(_utc_dict().minute);
			"getUTCSeconds": return int(_utc_dict().second);
			"getUTCMilliseconds": return posmod(int(floor(_ms)), 1000);
			"toString", "toUTCString": return _as3_to_string();
		return super._as3_call(method_name, args);


## Top-level JSON — mirrors Ruffle's avm2/globals/json.rs.
class As3JSON extends RefCounted:
	static func s_parse(text : String, reviver : Variant = null) -> Variant :
		var parsed : Variant = JSON.parse_string(text);
		var result : Variant = _from_godot(parsed);
		if (reviver is Callable) :
			result = _revive(result, "", reviver);
		return result;

	static func _from_godot(val : Variant) -> Variant :
		if (val is Array) :
			var out : Array = [];
			for item : Variant in val :
				out.append(_from_godot(item));
			return As3Array.new(out, false, true);
		if (val is Dictionary) :
			var obj := As3Object.new();
			obj._dyn = {};
			for k : Variant in val :
				obj._dyn[str(k)] = _from_godot(val[k]);
			return obj;
		return val;

	static func _revive(val : Variant, key : String, reviver : Callable) -> Variant :
		if (val is As3Array) :
			for i : int in range(val.elements.size()) :
				val.elements[i] = _revive(val.elements[i], str(i), reviver);
		elif (val is As3Object && val._dyn != null) :
			for k : Variant in val._dyn.keys() :
				var nv : Variant = _revive(val._dyn[k], str(k), reviver);
				if (nv is StringName && nv == As3Rt.UNDEFINED) :
					val._dyn.erase(k);
				else :
					val._dyn[k] = nv;
		return reviver.call(key, val);

	static func s_stringify(value : Variant, _replacer : Variant = null, space : Variant = null) -> String :
		var indent : String = "";
		if (space is int || space is float) :
			indent = " ".repeat(clampi(int(space), 0, 10));
		elif (space is String) :
			indent = (space as String).substr(0, 10);
		return JSON.stringify(_to_godot(value, 0), indent);

	static func _to_godot(val : Variant, depth : int) -> Variant :
		if (depth > 32 || val == null || val is bool || val is int || val is float || val is String) :
			return val;
		if (val is StringName && val == As3Rt.UNDEFINED) :
			return null;
		if (val is As3Array) :
			var arr : Array = [];
			for item : Variant in val.elements :
				arr.append(_to_godot(item, depth + 1));
			return arr;
		if (val is As3Object) :
			var d : Dictionary = {};
			if (val._dyn != null) :
				for k : Variant in val._dyn :
					var v : Variant = val._dyn[k];
					if (!(v is Callable) && !(v is StringName && v == As3Rt.UNDEFINED)) :
						d[str(k)] = _to_godot(v, depth + 1);
			return d;
		return str(val);


## flash.system.Capabilities — mirrors Ruffle's flash/system/capabilities.rs.
class As3Capabilities extends RefCounted:
	static func get_prop(name : String) -> Variant :
		match name :
			"version":
				var os_tag : String = "WIN" if OS.get_name() == "Windows" else ("MAC" if OS.get_name() == "macOS" else "LNX");
				return "%s 32,0,0,465" % os_tag;
			"os": return OS.get_name();
			"playerType": return "StandAlone";
			"language": return OS.get_locale_language();
			"manufacturer": return "Adobe " + OS.get_name();
			"cpuArchitecture": return "x86";
			"isDebugger": return false;
			"isEmbeddedInAcrobat": return false;
			"localFileReadDisable": return false;
			"hasAudio": return true;
			"hasMP3": return true;
			"hasAudioEncoder": return false;
			"hasVideoEncoder": return false;
			"hasEmbeddedVideo": return false;
			"hasStreamingVideo": return false;
			"hasStreamingAudio": return true;
			"hasScreenBroadcast": return false;
			"hasScreenPlayback": return false;
			"hasPrinting": return false;
			"hasAccessibility": return false;
			"hasIME": return false;
			"hasTLS": return true;
			"screenResolutionX": return float(DisplayServer.screen_get_size().x);
			"screenResolutionY": return float(DisplayServer.screen_get_size().y);
			"screenDPI": return float(DisplayServer.screen_get_dpi());
			"pixelAspectRatio": return 1.0;
			"screenColor": return "color";
			"touchscreenType": return "none";
			"supports32BitProcesses": return true;
			"supports64BitProcesses": return true;
			"avHardwareDisable": return true;
			"serverString": return "A=t&MP3=t&OS=%s&L=%s" % [OS.get_name(), OS.get_locale_language()];
		return null;


## flash.system.ApplicationDomain — mirrors Ruffle's flash/system/application_domain.rs.
class As3ApplicationDomain extends As3Object:
	var domain : Variant = null;
	var f_parentDomain : Variant = null;

	func _init(dom : Variant = null, parent_dom : Variant = null) -> void :
		domain = dom;
		f_parentDomain = parent_dom;

	func _as3_class_name() -> String :
		return "flash.system.ApplicationDomain";

	func m_hasDefinition(name : String) -> bool :
		if (domain == null) :
			return false;
		var norm : String = name.replace("::", ".");
		return domain._class_factories.has(norm) || domain._class_statics.has(norm) \
			|| domain._asset_stubs.has(norm) || domain._lazy_class_map.has(norm);

	func m_getDefinition(name : String) -> Variant :
		return domain.get_definition(name) if domain != null else null;

	func _as3_get(key : Variant) -> Variant :
		if (key == "parentDomain") :
			return f_parentDomain;
		return super._as3_get(key);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"hasDefinition": return m_hasDefinition(As3Rt.to_str(args[0]));
			"getDefinition": return m_getDefinition(As3Rt.to_str(args[0]));
		return super._as3_call(method_name, args);
