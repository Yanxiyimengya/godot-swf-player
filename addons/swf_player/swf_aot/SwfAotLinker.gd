@tool
class_name SwfAotLinker extends RefCounted;

## Links ABC units for a SwfFilm:
## - Builds inheritance hierarchy & topological order
## - Folds pure Asset Stub classes (BitmapData/Sound/ByteArray/MovieClip) into static descriptors
## - Computes deterministic name mangling & trait tables for early binding

const Abc = preload("../swf_runtime/avm2/SwfAbc.gd");

const BUILTIN_BASE_MAP : Dictionary = {
	"Object": "As3Object",
	"flash.events.EventDispatcher": "As3Display.As3EventDispatcher",
	"flash.display.DisplayObject": "As3Display.As3DisplayObject",
	"flash.display.InteractiveObject": "As3Display.As3DisplayObject",
	"flash.display.DisplayObjectContainer": "As3Display.As3DisplayObjectContainer",
	"flash.display.Sprite": "As3Display.As3Sprite",
	"flash.display.MovieClip": "As3Display.As3MovieClip",
	"flash.display.Bitmap": "As3Display.As3Bitmap",
	"flash.display.BitmapData": "As3Display.As3BitmapData",
	"flash.display.Loader": "As3Display.As3Loader",
	"flash.text.TextField": "As3Display.As3TextField",
	"flash.media.Sound": "As3Display.As3Sound",
	"flash.net.URLLoader": "As3Display.As3URLLoader",
	"flash.utils.ByteArray": "As3Data.As3ByteArray",
	"flash.events.Event": "As3Display.As3Event",
	"flash.events.MouseEvent": "As3Display.As3Event",
	"flash.events.KeyboardEvent": "As3Display.As3Event",
	"flash.geom.Point": "As3Geom.As3Point",
	"flash.geom.Rectangle": "As3Geom.As3Rectangle",
	"flash.geom.Matrix": "As3Geom.As3Matrix",
	"flash.geom.ColorTransform": "As3Geom.As3ColorTransform",
	"Error": "As3Data.As3Error",
	"TypeError": "As3Data.As3Error",
	"RangeError": "As3Data.As3Error",
	"ArgumentError": "As3Data.As3Error",
};

const ASSET_BASE_KINDS : Dictionary = {
	"flash.display.BitmapData": "bitmap_data",
	"flash.display.Bitmap": "bitmap_asset",
	"mx.core.BitmapAsset": "bitmap_asset",
	"flash.media.Sound": "sound",
	"mx.core.SoundAsset": "sound",
	"flash.utils.ByteArray": "binary",
	"mx.core.ByteArrayAsset": "binary",
	"flash.display.Sprite": "sprite",
	"flash.display.MovieClip": "movieclip",
};

static func link_film(film : SwfFilm, decoded_units : Array) -> Dictionary :
	var classes_by_qname : Dictionary = {}; # qname -> class_desc
	var class_list : Array[Dictionary] = [];
	var interfaces : Dictionary = {}; # qname -> iface_id
	var iface_traits : Dictionary = {}; # qname -> {abc, methods, getters, setters, supers}
	var next_iface_id : int = 1;

	# 1. Discover all classes and interfaces across ABC units
	for u : int in range(decoded_units.size()) :
		var abc : Abc = decoded_units[u];
		for ci : int in range(abc.instances.size()) :
			var inst : Dictionary = abc.instances[ci];
			var cls : Dictionary = abc.classes[ci];
			var qname : String = abc.qualified_name(inst.name);
			var super_qname : String = abc.qualified_name(inst.super) if inst.super > 0 else "Object";
			var is_iface : bool = (inst.flags & 4) != 0;
			if (is_iface) :
				if (!interfaces.has(qname)) :
					interfaces[qname] = next_iface_id;
					next_iface_id += 1;
				if (!iface_traits.has(qname)) :
					var im : Dictionary = {};
					var ig : Dictionary = {};
					var iset : Dictionary = {};
					var islots : Dictionary = {};
					_extract_traits(abc, inst.traits, islots, im, ig, iset);
					var supers : Array[String] = [];
					for if_idx : int in inst.get("interfaces", []) :
						var sqn : String = abc.qualified_name(if_idx);
						if (!sqn.is_empty()) :
							supers.append(sqn);
					iface_traits[qname] = {
						"abc": abc,
						"methods": im,
						"getters": ig,
						"setters": iset,
						"supers": supers,
					};
				continue;
			var desc : Dictionary = {
				"unit": u,
				"index": ci,
				"qname": qname,
				"super_qname": super_qname,
				"gd_name": "C_%d_%d" % [u, ci],
				"static_gd_name": "S_%d_%d" % [u, ci],
				"inst": inst,
				"cls": cls,
				"abc": abc,
				"is_stub": false,
				"stub_kind": "",
				"inst_slots": {},     # local_name -> {type, default_index, default_kind}
				"inst_methods": {},   # local_name -> method_idx
				"inst_getters": {},   # local_name -> method_idx
				"inst_setters": {},   # local_name -> method_idx
				"static_slots": {},
				"static_methods": {},
				"static_getters": {},
				"static_setters": {},
			};
			_extract_traits(abc, inst.traits, desc.inst_slots, desc.inst_methods, desc.inst_getters, desc.inst_setters);
			_extract_traits(abc, cls.traits, desc.static_slots, desc.static_methods, desc.static_getters, desc.static_setters);
			classes_by_qname[qname] = desc;
			class_list.append(desc);

	# 2. Detect pure Asset Stub classes (e.g., resources.swf's 800+ BitmapAsset/SoundAsset/ByteArrayAsset subclasses)
	var asset_stubs : Dictionary = {};
	for desc : Dictionary in class_list :
		if (!film.symbol_classes.has(desc.qname)) :
			continue;
		if (film.symbol_classes[desc.qname] == 0) :
			continue; # Never fold the document root class
		if (_is_pure_asset_stub(desc, classes_by_qname)) :
			var kind : String = _resolve_asset_kind(desc, classes_by_qname, film);
			if (!kind.is_empty()) :
				desc.is_stub = true;
				desc.stub_kind = kind;
				asset_stubs[desc.qname] = {"kind": kind, "symbol_id": film.symbol_classes[desc.qname]};

	# 3. Topological sort non-stub classes so base classes always precede subclasses
	var ordered : Array[Dictionary] = [];
	var visited : Dictionary = {};
	for desc : Dictionary in class_list :
		if (!desc.is_stub) :
			_topo_visit(desc, classes_by_qname, visited, ordered);

	# 4. Collect compile-time constant static primitives (TRAIT_CONST with primitive default,
	#    ONLY when class _cinit is trivial so _cinit cannot overwrite the constant at runtime)
	var const_statics : Dictionary = {}; # "qname.CONST" -> literal_str
	for desc : Dictionary in class_list :
		var abc : Abc = desc.abc;
		var cinit_body : Dictionary = abc.bodies.get(desc.cls.init, {});
		if (cinit_body.get("code", PackedByteArray()).size() > 12) :
			continue;
		for sname : String in desc.static_slots :
			var sinfo : Dictionary = desc.static_slots[sname];
			if (!sinfo.get("is_const", false)) :
				continue;
			var d_idx : int = sinfo.get("default_index", 0);
			var d_kind : int = sinfo.get("default_kind", 0);
			if (d_idx == 0) :
				continue;
			var lit : String = _const_primitive_literal(abc, d_idx, d_kind);
			if (!lit.is_empty()) :
				const_statics[desc.qname + "." + sname] = lit;

	# 5. Collect non-lazy top-level script initializers (e.g., frame/standalone ABC scripts)
	var scripts : Array[Dictionary] = [];
	for u : int in range(decoded_units.size()) :
		var abc : Abc = decoded_units[u];
		if (abc.lazy_init) :
			continue;
		for si : int in range(abc.scripts.size()) :
			var sc : Dictionary = abc.scripts[si];
			# Only emit scripts that are NOT purely trivial class-definition boilerplate (or have no classes)
			var is_class_only : bool = !sc.traits.is_empty();
			for t : Dictionary in sc.traits :
				if (t.kind != 4) : # 4 = Trait_Class
					is_class_only = false;
					break;
			if (!is_class_only) :
				scripts.append({"unit": u, "index": si, "init": sc.init, "abc": abc});

	return {
		"classes": ordered,
		"by_qname": classes_by_qname,
		"interfaces": interfaces,
		"iface_traits": iface_traits,
		"asset_stubs": asset_stubs,
		"const_statics": const_statics,
		"scripts": scripts,
	};

static func _const_primitive_literal(abc : Abc, index : int, kind : int) -> String :
	match kind :
		0x01:
			if (index < abc.strings.size()) :
				return "\"%s\"" % abc.strings[index].c_escape();
		0x03:
			if (index < abc.integers.size()) :
				return str(abc.integers[index]);
		0x04:
			if (index < abc.unsigned_integers.size()) :
				return str(abc.unsigned_integers[index]);
		0x06:
			if (index < abc.doubles.size()) :
				var dv : float = abc.doubles[index];
				if (is_nan(dv)) : return "NAN";
				if (is_inf(dv)) : return "-INF" if dv < 0.0 else "INF";
				var s : String = str(dv);
				if (!s.contains(".") && !s.contains("e") && !s.contains("E")) :
					s += ".0";
				return s;
		0x0a: return "false";
		0x0b: return "true";
	return "";

static func _extract_traits(abc : Abc, traits : Array, slots : Dictionary, methods : Dictionary,
		getters : Dictionary, setters : Dictionary) -> void :
	for t : Dictionary in traits :
		var lname : String = abc.local_name(t.name);
		if (lname.is_empty()) :
			continue;
		match t.kind :
			0, 6: # Slot / Const
				slots[lname] = {
					"type": abc.qualified_name(t.value) if t.value > 0 else "*",
					"default_index": t.get("default_index", 0),
					"default_kind": t.get("default_kind", 0),
					"qname": abc.qualified_name(t.name),
					"is_const": t.kind == 6,
				};
			1: # Method
				methods[lname] = t.value;
			2: # Getter
				getters[lname] = t.value;
			3: # Setter
				setters[lname] = t.value;

static func _is_pure_asset_stub(desc : Dictionary, by_qname : Dictionary) -> bool :
	if (!desc.inst_slots.is_empty() || !desc.inst_methods.is_empty()
			|| !desc.inst_getters.is_empty() || !desc.inst_setters.is_empty()
			|| !desc.static_slots.is_empty() || !desc.static_methods.is_empty()) :
		return false;
	var abc : Abc = desc.abc;
	var iinit_body : Dictionary = abc.bodies.get(desc.inst.init, {});
	var cinit_body : Dictionary = abc.bodies.get(desc.cls.init, {});
	# Trivial iinit/cinit are tiny (<= 24 bytes: getlocal_0, pushscope, getlocal_0, constructsuper, returnvoid)
	if (iinit_body.get("code", PackedByteArray()).size() > 28) :
		return false;
	if (cinit_body.get("code", PackedByteArray()).size() > 12) :
		return false;
	return !_resolve_asset_kind_chain(desc.super_qname, by_qname).is_empty();

static func _resolve_asset_kind_chain(qname : String, by_qname : Dictionary) -> String :
	var cur : String = qname;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (ASSET_BASE_KINDS.has(cur)) :
			return ASSET_BASE_KINDS[cur];
		if (by_qname.has(cur)) :
			cur = by_qname[cur].super_qname;
		else :
			break;
		guard += 1;
	return "";

static func _resolve_asset_kind(desc : Dictionary, by_qname : Dictionary, film : SwfFilm) -> String :
	var chain_kind : String = _resolve_asset_kind_chain(desc.super_qname, by_qname);
	if (!chain_kind.is_empty()) :
		return chain_kind;
	var sid : int = film.symbol_classes.get(desc.qname, -1);
	if (film.images.has(sid)) : return "bitmap_asset";
	if (film.sounds.has(sid)) : return "sound";
	if (film.binary_data.has(sid)) : return "binary";
	return "";

static func _topo_visit(desc : Dictionary, by_qname : Dictionary, visited : Dictionary, ordered : Array[Dictionary]) -> void :
	if (visited.has(desc.qname)) :
		return;
	visited[desc.qname] = true;
	if (by_qname.has(desc.super_qname) && !by_qname[desc.super_qname].is_stub) :
		_topo_visit(by_qname[desc.super_qname], by_qname, visited, ordered);
	ordered.append(desc);

static func resolve_gd_base(desc : Dictionary, by_qname : Dictionary) -> String :
	var sup : String = desc.super_qname;
	if (by_qname.has(sup) && !by_qname[sup].is_stub) :
		return by_qname[sup].gd_name;
	return BUILTIN_BASE_MAP.get(sup, "As3Object");

static func sanitize_ident(name : String) -> String :
	var out : String = "";
	for i : int in range(name.length()) :
		var ch : int = name.unicode_at(i);
		var ok : bool = (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95;
		out += name[i] if ok else "_";
	return out if !out.is_empty() else "_anon";
