@tool
class_name As3Domain extends RefCounted;

## AOT ActionScript 3 execution domain & Flash host runtime.
## Exposes the same host interface as SwfAvm2 while running compiled GDScript classes directly.

const MovieSource = preload("../SwfMovieSource.gd");
const AotCompiler = preload("../../swf_aot/SwfAotCompiler.gd");
const GarbageCollector = preload("As3GarbageCollector.gd");

const FUEL_CHUNK : int = 50000;
const FRAME_TIMEOUT_USEC : int = 5000000; # 5s watchdog per frame (accommodates heavy resource init frames)

# Session-wide cache of compiled AOT shard GDScripts keyed by "source_path:aot_ver:shard_idx".
static var _compiled_shard_cache : Dictionary = {};

var bitmap_backend : SwfBitmapBackend;
var stage : As3Display.As3Stage;
var document : As3Display.As3DisplayObject;
var render_revision : int = 0;
var diagnostic : String = "";

# Runtime execution guards (accessed directly by generated AOT code)
var virtual_ms : int = 0;
var fuel : int = FUEL_CHUNK;
var timed_out : bool = false;
var has_exc : bool = false;
var exc_val : Variant = null;
var trace_cb : Callable;

var _frame_deadline_usec : int = 0;
var _modules : Array = []; # Instantiated AOT module objects
var _lazy_films : Array[SwfFilm] = [];
var _lazy_class_map : Dictionary = {}; # qname -> [SwfFilm, shard_idx]
var _lazy_compiled : Dictionary = {}; # "film_id:shard_idx" -> true
var _class_factories : Dictionary = {}; # qname -> Callable(domain, args) -> Object
var _class_statics : Dictionary = {}; # qname -> Object (static fields/methods holder)
var _asset_stubs : Dictionary = {}; # qname -> {kind, film, symbol_id}
var _bitmap_symbols : Dictionary = {}; # qname -> ImageTexture
var _sound_symbols : Dictionary = {}; # qname -> Dictionary
var _binary_symbols : Dictionary = {}; # qname -> PackedByteArray
var _loaded_films : Dictionary = {}; # path -> SwfFilm
var _shared_objects : Dictionary = {}; # key -> As3SharedObject
var _pending_loads : Array[Dictionary] = [];
var _frame_targets : Array[WeakRef] = [];
var _frame_scripts : Dictionary = {}; # frame_idx -> Callable
var _audio_commands : Array[Dictionary] = [];
var _next_channel : int = 0;
var _audio_channels : Dictionary = {}; # channel id -> WeakRef(As3SoundChannel)
var _audio_positions : Dictionary = {}; # channel id -> playback position in ms
var _pressed_target : As3Display.As3DisplayObject;
var _hovered_target : As3Display.As3DisplayObject;
var _drag_target : As3Display.As3DisplayObject;
var _drag_offset : Vector2 = Vector2.ZERO;
var _drag_bounds : Variant = null;
var _movie_clips : Array[WeakRef] = [];
var _timers : Dictionary = {}; # id -> {delay, next_ms, once, cb, args}
var _next_timer_id : int = 1;
var _global_sound_transform : As3Data.As3SoundTransform = As3Data.As3SoundTransform.new();
var _film_frame_rate : float = 30.0;
var _virtual_ms_f : float = 0.0;
var _root_source_path : String = "";
var _creating_document : bool = false;
var _gc := GarbageCollector.new();
var _execution_depth : int = 0;
var _closing : bool = false;

func _init(backend : SwfBitmapBackend = null) -> void :
	bitmap_backend = backend if backend != null else SwfBitmapRenderingServerBackend.new();

func track_object(obj : As3Object) -> void :
	_gc.track(obj);

# Generated methods keep AVM2 temporaries in GDScript locals. Collection is safe
# only after all script calls (including calls re-entered by host signals) return.
func _execute(action : Callable) -> Variant :
	var previous : Variant = As3Object._allocation_domain;
	var previous_collector : Variant = As3Object._write_collector;
	As3Object._allocation_domain = self;
	As3Object._write_collector = _gc if _gc.needs_write_barrier() else null;
	_execution_depth += 1;
	var result : Variant = action.call();
	_execution_depth -= 1;
	As3Object._allocation_domain = previous;
	As3Object._write_collector = previous_collector;
	if (_execution_depth == 0 && _closing) :
		_shutdown();
	return result;

func shutdown() -> void :
	_closing = true;
	if (_execution_depth == 0) :
		_shutdown();

func _shutdown() -> void :
	stage = null;
	document = null;
	_pressed_target = null;
	exc_val = null;
	trace_cb = Callable();
	_frame_targets.clear();
	_frame_scripts.clear();
	_pending_loads.clear();
	_class_factories.clear();
	_class_statics.clear();
	_shared_objects.clear();
	for module : Variant in _modules :
		module._statics.clear();
		module._dom = null;
	_modules.clear();
	_lazy_class_map.clear();
	_lazy_compiled.clear();
	_lazy_films.clear();
	_loaded_films.clear();
	_asset_stubs.clear();
	_bitmap_symbols.clear();
	_sound_symbols.clear();
	_binary_symbols.clear();
	_audio_commands.clear();
	_audio_channels.clear();
	_audio_positions.clear();
	profile_tags.clear();
	_profile_api.clear();
	_profile_last.clear();
	_profile_dump_last.clear();
	_gc.collect([]);
	bitmap_backend.release_all();

func reset_watchdog(timeout_usec : int = FRAME_TIMEOUT_USEC) -> void :
	fuel = FUEL_CHUNK;
	timed_out = false;
	has_exc = false;
	exc_val = null;
	_frame_deadline_usec = Time.get_ticks_usec() + timeout_usec;

func check_timeout() -> bool :
	if (timed_out) :
		return true;
	if (Time.get_ticks_usec() >= _frame_deadline_usec) :
		timed_out = true;
		diagnostic = "AOT script execution timed out";
		return true;
	fuel = FUEL_CHUNK;
	return false;

func raise(val : Variant) -> void :
	has_exc = true;
	exc_val = val;
	diagnostic = "Uncaught exception: %s" % As3Rt.to_str(val);

func do_trace(args : Array) -> void :
	if (trace_cb.is_valid()) :
		var parts := PackedStringArray();
		for a : Variant in args :
			parts.append(As3Rt.to_str(a));
		trace_cb.call(" ".join(parts).replace("\r", "\n"));

func mark_render_dirty() -> void :
	render_revision += 1;

func is_on_stage(obj : As3Display.As3DisplayObject) -> bool :
	if (document == null && _creating_document) :
		return true;
	var cur : As3Display.As3DisplayObject = obj;
	var depth : int = 0;
	while cur != null && depth < 128 :
		if (cur == document || cur == stage) :
			return true;
		cur = cur._g_parent() as As3Display.As3DisplayObject;
		depth += 1;
	return false;

func register_frame_target(target : As3Display.As3EventDispatcher) -> void :
	for wr : WeakRef in _frame_targets :
		if (wr.get_ref() == target) :
			return;
	_frame_targets.append(weakref(target));

func unregister_frame_target(target : As3Display.As3EventDispatcher) -> void :
	for i : int in range(_frame_targets.size() - 1, -1, -1) :
		var obj : Variant = _frame_targets[i].get_ref();
		if (obj == null || obj == target) :
			_frame_targets.remove_at(i);

func register_frame_script(frame : int, cb : Callable) -> void :
	var target : Object = cb.get_object();
	if (target is As3Object && !cb.is_custom()) :
		cb = As3Rt.bind_method(target, cb.get_method());
	_frame_scripts[frame] = cb;

func register_class(qname : String, factory : Callable, statics : Variant = null) -> void :
	if (_class_statics.has(qname)) :
		return; # AVM2 ApplicationDomain: first definition wins
	_class_factories[qname] = factory;
	if (statics != null) :
		_class_statics[qname] = statics;

func ensure_class_loaded(qname : String) -> void :
	if (_class_statics.has(qname) || !_lazy_class_map.has(qname)) :
		return;
	var entry : Array = _lazy_class_map[qname];
	_compile_lazy_shard(entry[0] as SwfFilm, int(entry[1]));

func _compile_lazy_shard(film : SwfFilm, shard_idx : int) -> Error :
	if (film == null || shard_idx < 0 || shard_idx >= film.aot_shard_sources.size()) :
		return OK;
	var key : String = "%d:%d" % [film.get_instance_id(), shard_idx];
	if (_lazy_compiled.has(key)) :
		return OK;
	_lazy_compiled[key] = true;
	var use_cache : bool = !film.source_path.is_empty();
	var src : String = film.aot_shard_sources[shard_idx];
	var cache_key : String = "%s:%d:%d:%d" % [film.source_path, film.aot_format_version, shard_idx, src.hash()];
	var script : GDScript = _compiled_shard_cache.get(cache_key) if use_cache else null;
	if (script == null) :
		script = GDScript.new();
		script.source_code = src;
		var err : Error = script.reload();
		if (err != OK) :
			diagnostic = "Failed to compile lazy AOT shard %d (%s)" % [shard_idx, error_string(err)];
			return err;
		if (use_cache) :
			_compiled_shard_cache[cache_key] = script;
	var mod : Variant = script.new();
	if (mod == null) :
		diagnostic = "Failed to instantiate lazy AOT shard %d" % shard_idx;
		return ERR_UNAVAILABLE;
	_modules.append(mod);
	mod.register_into(self);
	return OK;

func get_static(qname : String) -> Variant :
	ensure_class_loaded(qname);
	return _class_statics.get(qname);

func get_static_or_name(qname : String) -> Variant :
	ensure_class_loaded(qname);
	return _class_statics.get(qname, qname);

func get_definition(qname : String) -> Variant :
	var norm : String = qname.replace("::", ".");
	ensure_class_loaded(norm);
	if (_class_statics.has(norm)) :
		return _class_statics[norm];
	if (_class_factories.has(norm) || _asset_stubs.has(norm)) :
		return norm;
	return norm;

func construct_by_name(qname : String, args : Array = []) -> Variant :
	if (As3Object._allocation_domain != self) :
		return _execute(construct_by_name.bind(qname, args));
	var norm : String = qname.replace("::", ".");
	ensure_class_loaded(norm);
	if (_asset_stubs.has(norm)) :
		return _construct_asset_stub(norm, _asset_stubs[norm]);
	if (_class_factories.has(norm)) :
		return (_class_factories[norm] as Callable).call(self, args);
	return construct_builtin(norm, args);

func _construct_asset_stub(qname : String, stub : Dictionary) -> Variant :
	var kind : String = stub.get("kind", "");
	match kind :
		"bitmap_data":
			var tex : ImageTexture = _bitmap_symbols.get(qname);
			var bd := As3Display.As3BitmapData.new(self);
			if (tex != null) :
				var img : Image = tex.get_image();
				if (img != null) :
					bd.init_from_image(self, img, true);
			return bd;
		"bitmap_asset", "bitmap":
			var tex : ImageTexture = _bitmap_symbols.get(qname);
			var bd := As3Display.As3BitmapData.new(self);
			if (tex != null) :
				var img : Image = tex.get_image();
				if (img != null) :
					bd.init_from_image(self, img, true);
			return As3Display.As3Bitmap.new(self, bd);
		"sound":
			var snd := As3Display.As3Sound.new(self);
			snd.sound_data = _sound_symbols.get(qname, {});
			return snd;
		"binary":
			var bytes : PackedByteArray = _binary_symbols.get(qname, PackedByteArray());
			return As3Data.As3ByteArray.new(bytes.duplicate());
		"sprite":
			return As3Display.As3Sprite.new(self);
		_:
			return As3Display.As3MovieClip.new(self);

func construct_builtin(name : String, args : Array) -> Variant :
	if (As3Object._allocation_domain != self) :
		return _execute(construct_builtin.bind(name, args));
	var argc : int = args.size();
	match name :
		"Object": return As3Object.new();
		"Array":
			if (argc == 1 && (args[0] is int || args[0] is float)) :
				var arr : Array = [];
				arr.resize(maxi(0, int(args[0])));
				arr.fill(As3Rt.UNDEFINED);
				return As3Data.As3Array.new(arr, false, true);
			return As3Data.As3Array.new(args.duplicate(), false, true);
		"__AS3__.vec.Vector", "Vector":
			var len_v : int = maxi(0, As3Rt.i32(args[0])) if argc >= 1 else 0;
			var fixed_v : bool = As3Rt.truthy(args[1]) if argc >= 2 else false;
			var arr : Array = [];
			arr.resize(len_v);
			arr.fill(null);
			return As3Data.As3Array.new(arr, fixed_v, false);
		"flash.utils.Dictionary":
			return As3Data.As3Dictionary.new(As3Rt.truthy(args[0]) if argc >= 1 else false);
		"flash.utils.ByteArray":
			return As3Data.As3ByteArray.new();
		"flash.geom.Point":
			return As3Geom.As3Point.new(As3Rt.num(args[0]) if argc >= 1 else 0.0, As3Rt.num(args[1]) if argc >= 2 else 0.0);
		"flash.geom.Rectangle":
			return As3Geom.As3Rectangle.new(
				As3Rt.num(args[0]) if argc >= 1 else 0.0, As3Rt.num(args[1]) if argc >= 2 else 0.0,
				As3Rt.num(args[2]) if argc >= 3 else 0.0, As3Rt.num(args[3]) if argc >= 4 else 0.0);
		"flash.geom.Matrix":
			return As3Geom.As3Matrix.new(
				As3Rt.num(args[0]) if argc >= 1 else 1.0, As3Rt.num(args[1]) if argc >= 2 else 0.0,
				As3Rt.num(args[2]) if argc >= 3 else 0.0, As3Rt.num(args[3]) if argc >= 4 else 1.0,
				As3Rt.num(args[4]) if argc >= 5 else 0.0, As3Rt.num(args[5]) if argc >= 6 else 0.0);
		"flash.geom.ColorTransform":
			return As3Geom.As3ColorTransform.new(
				As3Rt.num(args[0]) if argc >= 1 else 1.0, As3Rt.num(args[1]) if argc >= 2 else 1.0,
				As3Rt.num(args[2]) if argc >= 3 else 1.0, As3Rt.num(args[3]) if argc >= 4 else 1.0,
				As3Rt.num(args[4]) if argc >= 5 else 0.0, As3Rt.num(args[5]) if argc >= 6 else 0.0,
				As3Rt.num(args[6]) if argc >= 7 else 0.0, As3Rt.num(args[7]) if argc >= 8 else 0.0);
		"flash.filters.BlurFilter":
			return As3Geom.As3BlurFilter.new(
				As3Rt.num(args[0]) if argc >= 1 else 4.0, As3Rt.num(args[1]) if argc >= 2 else 4.0,
				As3Rt.i32(args[2]) if argc >= 3 else 1);
		"flash.filters.GlowFilter":
			return As3Geom.As3GlowFilter.new(
				As3Rt.u32(args[0]) if argc >= 1 else 0xff0000, As3Rt.num(args[1]) if argc >= 2 else 1.0,
				As3Rt.num(args[2]) if argc >= 3 else 6.0, As3Rt.num(args[3]) if argc >= 4 else 6.0,
				As3Rt.num(args[4]) if argc >= 5 else 2.0, As3Rt.i32(args[5]) if argc >= 6 else 1,
				As3Rt.truthy(args[6]) if argc >= 7 else false, As3Rt.truthy(args[7]) if argc >= 8 else false);
		"flash.filters.DropShadowFilter":
			return As3Geom.As3DropShadowFilter.new(
				As3Rt.num(args[0]) if argc >= 1 else 4.0, As3Rt.num(args[1]) if argc >= 2 else 45.0,
				As3Rt.u32(args[2]) if argc >= 3 else 0x000000, As3Rt.num(args[3]) if argc >= 4 else 1.0,
				As3Rt.num(args[4]) if argc >= 5 else 4.0, As3Rt.num(args[5]) if argc >= 6 else 4.0,
				As3Rt.num(args[6]) if argc >= 7 else 1.0, As3Rt.i32(args[7]) if argc >= 8 else 1,
				As3Rt.truthy(args[8]) if argc >= 9 else false, As3Rt.truthy(args[9]) if argc >= 10 else false,
				As3Rt.truthy(args[10]) if argc >= 11 else false);
		"flash.filters.BevelFilter":
			return As3Geom.As3BevelFilter.new(
				As3Rt.num(args[0]) if argc >= 1 else 4.0, As3Rt.num(args[1]) if argc >= 2 else 45.0,
				As3Rt.u32(args[2]) if argc >= 3 else 0xffffff, As3Rt.num(args[3]) if argc >= 4 else 1.0,
				As3Rt.u32(args[4]) if argc >= 5 else 0x000000, As3Rt.num(args[5]) if argc >= 6 else 1.0,
				As3Rt.num(args[6]) if argc >= 7 else 4.0, As3Rt.num(args[7]) if argc >= 8 else 4.0,
				As3Rt.num(args[8]) if argc >= 9 else 1.0, As3Rt.i32(args[9]) if argc >= 10 else 1,
				As3Rt.to_str(args[10]) if argc >= 11 else "inner", As3Rt.truthy(args[11]) if argc >= 12 else false);
		"flash.filters.ColorMatrixFilter":
			return As3Geom.As3ColorMatrixFilter.new(args[0] if argc >= 1 else null);
		"flash.filters.ConvolutionFilter":
			return As3Geom.As3ConvolutionFilter.new(
				As3Rt.i32(args[0]) if argc >= 1 else 0, As3Rt.i32(args[1]) if argc >= 2 else 0,
				args[2] if argc >= 3 else null, As3Rt.num(args[3]) if argc >= 4 else 1.0,
				As3Rt.num(args[4]) if argc >= 5 else 0.0, As3Rt.truthy(args[5]) if argc >= 6 else true,
				As3Rt.truthy(args[6]) if argc >= 7 else true, As3Rt.u32(args[7]) if argc >= 8 else 0,
				As3Rt.num(args[8]) if argc >= 9 else 0.0);
		"flash.filters.GradientGlowFilter":
			return As3Geom.As3GradientGlowFilter.new(
				As3Rt.num(args[0]) if argc >= 1 else 4.0, As3Rt.num(args[1]) if argc >= 2 else 45.0,
				args[2] if argc >= 3 else null, args[3] if argc >= 4 else null, args[4] if argc >= 5 else null,
				As3Rt.num(args[5]) if argc >= 6 else 4.0, As3Rt.num(args[6]) if argc >= 7 else 4.0,
				As3Rt.num(args[7]) if argc >= 8 else 1.0, As3Rt.i32(args[8]) if argc >= 9 else 1,
				As3Rt.to_str(args[9]) if argc >= 10 else "inner", As3Rt.truthy(args[10]) if argc >= 11 else false);
		"flash.filters.GradientBevelFilter":
			return As3Geom.As3GradientBevelFilter.new(
				As3Rt.num(args[0]) if argc >= 1 else 4.0, As3Rt.num(args[1]) if argc >= 2 else 45.0,
				args[2] if argc >= 3 else null, args[3] if argc >= 4 else null, args[4] if argc >= 5 else null,
				As3Rt.num(args[5]) if argc >= 6 else 4.0, As3Rt.num(args[6]) if argc >= 7 else 4.0,
				As3Rt.num(args[7]) if argc >= 8 else 1.0, As3Rt.i32(args[8]) if argc >= 9 else 1,
				As3Rt.to_str(args[9]) if argc >= 10 else "inner", As3Rt.truthy(args[10]) if argc >= 11 else false);
		"flash.filters.DisplacementMapFilter":
			return As3Geom.As3DisplacementMapFilter.new(
				args[0] if argc >= 1 else null, args[1] if argc >= 2 else null,
				As3Rt.u32(args[2]) if argc >= 3 else 0, As3Rt.u32(args[3]) if argc >= 4 else 0,
				As3Rt.num(args[4]) if argc >= 5 else 0.0, As3Rt.num(args[5]) if argc >= 6 else 0.0,
				As3Rt.to_str(args[6]) if argc >= 7 else "wrap", As3Rt.u32(args[7]) if argc >= 8 else 0,
				As3Rt.num(args[8]) if argc >= 9 else 0.0);
		"flash.filters.BitmapFilter":
			return As3Geom.As3BitmapFilter.new();
		"flash.geom.Transform":
			return As3Geom.As3Transform.new(args[0] if argc >= 1 && args[0] is As3Object else null);
		"flash.display.BitmapData":
			var w : int = As3Rt.i32(args[0]) if argc >= 1 else 0;
			var h : int = As3Rt.i32(args[1]) if argc >= 2 else 0;
			var tr : bool = As3Rt.truthy(args[2]) if argc >= 3 else true;
			var fc : int = As3Rt.u32(args[3]) if argc >= 4 else 0xffffffff;
			return As3Display.As3BitmapData.new(self, w, h, tr, fc);
		"flash.display.Bitmap":
			var bd : As3Display.As3BitmapData = args[0] if argc >= 1 && args[0] is As3Display.As3BitmapData else null;
			var snap : String = As3Rt.to_str(args[1]) if argc >= 2 else "auto";
			var sm : bool = As3Rt.truthy(args[2]) if argc >= 3 else false;
			return As3Display.As3Bitmap.new(self, bd, snap, sm);
		"flash.display.Shape": return As3Display.As3Shape.new(self);
		"flash.display.SimpleButton":
			return As3Display.As3SimpleButton.new(self,
				args[0] if argc >= 1 else null, args[1] if argc >= 2 else null,
				args[2] if argc >= 3 else null, args[3] if argc >= 4 else null);
		"flash.display.FrameLabel":
			return As3Display.As3FrameLabel.new(As3Rt.to_str(args[0]) if argc >= 1 else "", As3Rt.i32(args[1]) if argc >= 2 else 1);
		"flash.display.Scene":
			return As3Display.As3Scene.new(As3Rt.to_str(args[0]) if argc >= 1 else "Scene 1",
				args[1] if argc >= 2 else null, As3Rt.i32(args[2]) if argc >= 3 else 1);
		"flash.display.Sprite": return As3Display.As3Sprite.new(self);
		"flash.display.MovieClip": return As3Display.As3MovieClip.new(self);
		"flash.display.Loader": return As3Display.As3Loader.new(self);
		"flash.text.TextField": return As3Display.As3TextField.new(self);
		"flash.text.TextFormat":
			return As3Display.As3TextFormat.new(args[0] if argc >= 1 else null, args[1] if argc >= 2 else null, args[2] if argc >= 3 else null);
		"flash.utils.Timer":
			return As3Display.As3Timer.new(self, As3Rt.num(args[0]) if argc >= 1 else 0.0, As3Rt.i32(args[1]) if argc >= 2 else 0);
		"flash.system.ApplicationDomain":
			return As3Data.As3ApplicationDomain.new(self, args[0] if argc >= 1 else null);
		"flash.events.Event", "flash.events.MouseEvent", "flash.events.KeyboardEvent", \
		"flash.events.IOErrorEvent", "flash.events.SecurityErrorEvent", "flash.events.ProgressEvent", \
		"flash.events.TimerEvent", "flash.events.FocusEvent", "flash.events.TextEvent", \
		"flash.events.FullScreenEvent", "flash.events.NetStatusEvent", "flash.events.AsyncErrorEvent", \
		"flash.events.StatusEvent", "flash.events.DataEvent", "flash.events.ErrorEvent":
			return As3Display.As3Event.new(As3Rt.to_str(args[0]) if argc >= 1 else "",
				As3Rt.truthy(args[1]) if argc >= 2 else false, As3Rt.truthy(args[2]) if argc >= 3 else false);
		"flash.events.EventDispatcher":
			return As3Display.As3EventDispatcher.new(self, args[0] if argc >= 1 else null);
		"flash.net.URLRequest":
			return As3Data.As3URLRequest.new(As3Rt.to_str(args[0]) if argc >= 1 else "");
		"flash.net.URLLoader":
			var ul := As3Display.As3URLLoader.new(self);
			if (argc >= 1 && args[0] is As3Data.As3URLRequest) :
				ul.m_load(args[0]);
			return ul;
		"flash.media.Sound":
			var s := As3Display.As3Sound.new(self);
			if (argc >= 1 && args[0] is As3Data.As3URLRequest) :
				s.m_load(args[0]);
			return s;
		"flash.media.SoundTransform":
			return As3Data.As3SoundTransform.new(As3Rt.num(args[0]) if argc >= 1 else 1.0, As3Rt.num(args[1]) if argc >= 2 else 0.0);
		"Date":
			return As3Data.As3Date.new(args);
		"RegExp":
			return As3Data.As3RegExp.new(As3Rt.to_str(args[0]) if argc >= 1 else "", As3Rt.to_str(args[1]) if argc >= 2 else "");
		"XML":
			return As3Data.As3XML.new(args[0] if argc >= 1 else "");
		"XMLList":
			return As3Data.As3XMLList.new();
		"Error", "TypeError", "RangeError", "ArgumentError", "URIError", "EvalError", \
		"ReferenceError", "SecurityError", "SyntaxError", "VerifyError", "DefinitionError", \
		"flash.errors.EOFError", "flash.errors.IOError", "flash.errors.IllegalOperationError", \
		"flash.errors.MemoryError", "flash.errors.ScriptTimeoutError":
			var err := As3Data.As3Error.new(args[0] if argc >= 1 else "", As3Rt.i32(args[1]) if argc >= 2 else 0);
			err.f_name = name;
			return err;
	return As3Object.new();

func get_shared_object(name : String) -> As3Display.As3SharedObject :
	var key : String = (_root_source_path + "\n" + name).sha256_text();
	if (_shared_objects.has(key)) :
		return _shared_objects[key];
	var path : String = "user://swf_shared_objects/" + key + ".json";
	var so := As3Display.As3SharedObject.new(path);
	if (FileAccess.file_exists(path)) :
		var f : FileAccess = FileAccess.open(path, FileAccess.READ);
		if (f != null && f.get_length() <= 1048576) :
			var parsed : Variant = JSON.parse_string(f.get_as_text());
			if (parsed is Dictionary) :
				so.f_data._dyn = parsed;
	_shared_objects[key] = so;
	return so;

# --- Host Runtime Lifecycle (SwfAvm2-compatible interface) ---

func start(film : SwfFilm, trace_output : Callable) -> Error :
	return _execute(_start.bind(film, trace_output));

func _start(film : SwfFilm, trace_output : Callable) -> Error :
	As3Object.trace_audio = OS.get_environment("SWF_AUDIO_TRACE") == "1";
	_profile_log = OS.get_environment("SWF_AOT_PROFILE") == "1";
	if (_profile_log) : set_profiling(true);
	trace_cb = trace_output;
	_root_source_path = film.source_path;
	stage = As3Display.As3Stage.new(self);
	stage.f_stageWidth = int(film.stage_rect.size.x);
	stage.f_stageHeight = int(film.stage_rect.size.y);
	stage.f_frameRate = film.frame_rate;
	_film_frame_rate = film.frame_rate if film.frame_rate > 0.0 else 30.0;
	_virtual_ms_f = 0.0;
	reset_watchdog(10000000); # Allow generous startup budget
	var st : Error = _register_film(film);
	if (st != OK) :
		return st;
	_creating_document = true;
	document = _create_document(film);
	_creating_document = false;
	if (document == null) :
		return ERR_UNAVAILABLE;
	if (timed_out) :
		return ERR_TIMEOUT;
	if (has_exc) :
		return FAILED;
	return OK;

func _register_film(film : SwfFilm) -> Error :
	for sym_name : String in film.symbol_classes :
		var id : int = film.symbol_classes[sym_name];
		if (film.images.has(id) && !_bitmap_symbols.has(sym_name)) :
			_bitmap_symbols[sym_name] = film.images[id];
		if (film.sounds.has(id) && !_sound_symbols.has(sym_name)) :
			_sound_symbols[sym_name] = film.sounds[id];
		if (film.binary_data.has(id) && !_binary_symbols.has(sym_name)) :
			_binary_symbols[sym_name] = film.binary_data[id];

	var shards : Array[GDScript] = film.aot_shards;
	var shard_sources : PackedStringArray = film.aot_shard_sources;
	var class_to_shard : Dictionary = film.aot_class_to_shard;
	var stubs : Dictionary = film.aot_asset_stubs;
	if (!film.abc_blocks.is_empty() && (film.aot_format_version != AotCompiler.AOT_FORMAT_VERSION ||
			(shards.is_empty() && shard_sources.is_empty() && stubs.is_empty()))) :
		# Dynamically loaded movies and older imports use the current runtime compiler.
		var compiled : Dictionary = AotCompiler.compile_film(film, false);
		if (compiled.get("status", FAILED) != OK) :
			diagnostic = compiled.get("diagnostic", "AOT Mini-JIT failed");
			return compiled.get("status", ERR_UNAVAILABLE);
		shards = compiled.shards;
		shard_sources = compiled.get("shard_sources", PackedStringArray());
		class_to_shard = compiled.get("class_to_shard", {});
		stubs = compiled.asset_stubs;
		film.aot_shards = shards;
		film.aot_shard_sources = shard_sources;
		film.aot_class_to_shard = class_to_shard;
		film.aot_asset_stubs = stubs;
		film.aot_format_version = AotCompiler.AOT_FORMAT_VERSION;

	for stub_name : String in stubs :
		if (!_asset_stubs.has(stub_name)) :
			_asset_stubs[stub_name] = stubs[stub_name];

	if (!shard_sources.is_empty()) :
		_lazy_films.append(film);
		# Register lazy class map (skipping classes already defined by earlier SWFs).
		for qname : String in class_to_shard :
			if (!_class_statics.has(qname) && !_lazy_class_map.has(qname)) :
				_lazy_class_map[qname] = [film, int(class_to_shard[qname])];
		# Compile only Shard 0 eagerly on main thread; all other shards compile on first touch.
		var err0 : Error = _compile_lazy_shard(film, 0);
		if (err0 != OK) :
			return err0;
		return OK;

	for script : GDScript in shards :
		if (script == null) :
			continue;
		var mod : Variant = script.new();
		if (mod == null) :
			diagnostic = "Failed to instantiate AOT shard";
			return ERR_UNAVAILABLE;
		_modules.append(mod);
		mod.register_into(self);
	return OK;

func _create_document(film : SwfFilm) -> As3Display.As3DisplayObject :
	for sym_name : String in film.symbol_classes :
		if (film.symbol_classes[sym_name] != 0) :
			continue;
		var doc : Variant = construct_by_name(sym_name, []);
		if (doc is As3Display.As3DisplayObject) :
			return doc;
		diagnostic = "Document class '%s' is not a DisplayObject" % sym_name;
		return null;
	return As3Display.As3MovieClip.new(self);

func queue_swf_load(loader : As3Display.As3Loader, url : String, version : int) -> void :
	_pending_loads.append({"kind": "swf", "target": loader, "url": url, "version": version,
		"key": MovieSource.script_dependency_path(url, _root_source_path)});

func queue_url_load(loader : As3Display.As3URLLoader, url : String, version : int) -> void :
	_pending_loads.append({"kind": "url", "target": loader, "url": url, "version": version,
		"key": MovieSource.script_dependency_path(url, _root_source_path)});

func queue_sound_load(sound : As3Display.As3Sound, url : String, version : int) -> void :
	_pending_loads.append({"kind": "sound", "target": sound, "url": url, "version": version,
		"key": MovieSource.script_dependency_path(url, _root_source_path)});

func queue_audio_play(data : Dictionary, in_point : float, loops : int, volume : float, pan : float = 0.0) -> int :
	_next_channel += 1;
	if (_audio_commands.size() < 256) :
		if (As3Object.trace_audio) :
			print("ATRACE f=", As3Object.trace_frame, " queue ch=", _next_channel, " len=",
				data.get("length", 0.0), " loops=", loops, " vol=", volume, " cmds=", _audio_commands.size());
		_audio_commands.append({"channel": _next_channel, "data": data, "in_point": in_point,
			"loops": loops, "volume": volume, "pan": pan, "queued_ms": Time.get_ticks_msec()});
	elif (As3Object.trace_audio) :
		print("ATRACE DROP play ch=", _next_channel, " len=", data.get("length", 0.0));
	return _next_channel;

## Coalesces per-frame volume/pan changes for a channel, so a music fade cannot
## flood the command buffer and starve later play/stop commands.
func queue_audio_transform(channel : int, volume : float, pan : float) -> void :
	for index : int in range(_audio_commands.size() - 1, -1, -1) :
		var command : Dictionary = _audio_commands[index];
		if (command.get("channel", 0) == channel && command.get("transform", false)) :
			command.volume = volume;
			command.pan = pan;
			command.queued_ms = Time.get_ticks_msec();
			return;
	if (_audio_commands.size() < 256) :
		_audio_commands.append({"channel": channel, "transform": true, "volume": volume,
			"pan": pan, "queued_ms": Time.get_ticks_msec()});

func queue_audio_stop(channel : int) -> void :
	if (_audio_commands.size() < 256) :
		_audio_commands.append({"channel": channel, "stop": true, "queued_ms": Time.get_ticks_msec()});

func take_audio_commands() -> Array[Dictionary] :
	var out : Array[Dictionary] = _audio_commands;
	_audio_commands = [];
	return out;

func register_audio_channel(channel_id : int, channel : As3Data.As3SoundChannel) -> void :
	_audio_channels[channel_id] = weakref(channel);

func unregister_audio_channel(channel_id : int) -> void :
	_audio_channels.erase(channel_id);

## Mirrors in-place SoundTransform mutations (channel.soundTransform.volume = x)
## into queued mixer updates.
func sync_audio_transforms() -> void :
	if (_audio_channels.is_empty()) :
		return;
	for channel_id : int in _audio_channels.keys() :
		var weak : Variant = _audio_channels[channel_id];
		var channel : Variant = weak.get_ref() if weak is WeakRef else null;
		if (channel == null) :
			_audio_channels.erase(channel_id);
		else :
			channel._sync_audio_transform();

func audio_position_ms(channel_id : int) -> float :
	return float(_audio_positions.get(channel_id, 0.0));

## Called by the host each frame with the positions of all live voices and the
## ids of voices that ended naturally, so SoundChannel.position and the
## `soundComplete` event stay in sync with real playback.
func report_audio_state(positions : Dictionary, finished : Array) -> void :
	_audio_positions = positions;
	if (finished.is_empty()) :
		return;
	_execute(func() -> void :
		for channel_id : int in finished :
			var weak : Variant = _audio_channels.get(channel_id);
			var channel : Variant = weak.get_ref() if weak is WeakRef else null;
			_audio_channels.erase(channel_id);
			if (channel != null) :
				if (As3Object.trace_audio) :
					print("ATRACE complete ch=", channel_id);
				channel._set_complete_position();
				channel.m_dispatchEvent(As3Display.As3Event.new("soundComplete")));

func reset_audio_state() -> void :
	_audio_positions.clear();
	_audio_channels.clear();

func flush_loads(trace_output : Callable) -> Error :
	return _execute(_flush_loads.bind(trace_output));

func _flush_loads(trace_output : Callable) -> Error :
	trace_cb = trace_output;
	if (_pending_loads.is_empty()) :
		return OK;
	reset_watchdog(10000000);
	var requests : Array[Dictionary] = _pending_loads;
	_pending_loads = [];
	for req : Dictionary in requests :
		match req.kind :
			"swf":
				var loader : As3Display.As3Loader = req.target;
				if (loader._load_version != req.version) : continue;
				var film : Variant = _loaded_films.get(req.key);
				if (film == null) :
					film = MovieSource.read(req.key) if !req.key.is_empty() else ERR_UNAUTHORIZED;
					if (film is SwfFilm) :
						_loaded_films[req.key] = film;
						var reg_err : Error = _register_film(film);
						if (reg_err != OK) : return reg_err;
				if (film is int) :
					var err_ev := As3Display.As3Event.new("ioError");
					err_ev.f_text = error_string(film);
					loader._loader_info.m_dispatchEvent(err_ev);
					continue;
				var child : As3Display.As3DisplayObject = _create_document(film);
				if (child != null) :
					loader.m_addChild(child);
					loader._loaded_content = child;
				var ok_ev := As3Display.As3Event.new("complete");
				loader._loader_info.m_dispatchEvent(ok_ev);
			"url":
				var uloader : As3Display.As3URLLoader = req.target;
				if (uloader._load_version != req.version) : continue;
				var file : FileAccess = FileAccess.open(req.key, FileAccess.READ) if !req.key.is_empty() else null;
				if (file == null) :
					var err_ev := As3Display.As3Event.new("ioError");
					uloader.m_dispatchEvent(err_ev);
					continue;
				var bytes : PackedByteArray = file.get_buffer(file.get_length());
				if (uloader.f_dataFormat == "binary") :
					uloader.f_data = As3Data.As3ByteArray.new(bytes);
					uloader._gc_write(uloader.f_data);
				else :
					uloader.f_data = _decode_flash_utf8(bytes);
				uloader.m_dispatchEvent(As3Display.As3Event.new("complete"));
			"sound":
				var snd : As3Display.As3Sound = req.target;
				if (snd._load_version != req.version) : continue;
				var file : FileAccess = FileAccess.open(req.key, FileAccess.READ) if !req.key.is_empty() else null;
				if (file == null) :
					snd._cancel_queued_plays();
					snd.m_dispatchEvent(As3Display.As3Event.new("ioError"));
					continue;
				var stream : AudioStreamMP3 = AudioStreamMP3.load_from_buffer(file.get_buffer(file.get_length()));
				if (stream == null) :
					snd._cancel_queued_plays();
					snd.m_dispatchEvent(As3Display.As3Event.new("ioError"));
					continue;
				snd.sound_data = {"stream": stream, "length": stream.get_length(), "delay": 0.0};
				# Match Flash: plays requested while loading start before `complete`.
				snd._flush_queued_plays();
				snd.m_dispatchEvent(As3Display.As3Event.new("complete"));
		if (timed_out) : return ERR_TIMEOUT;
		if (has_exc) : return FAILED;
	return OK;

const PROFILE_WINDOW_SCALARS = ["avm_usec", "api_usec", "api_overhead", "script_usec", "dispatch_usec", "frame_script_usec",
	"mark_usec", "sweep_usec", "sweep_count", "allocations"];

var _profile_enabled : bool = false;
var _profile_avm_usec : int = 0;
var _profile_log : bool = false;
var _profile_updates : int = 0;
var _profile_last : Dictionary = {};
var _profile_dump_last : Dictionary = {};
var _profile_api_usec : int = 0;
var _profile_api : Dictionary = {}; # AS3-facing BitmapData method -> {"usec": int, "calls": int}
var _profile_dispatch_usec : int = 0;
var _profile_frame_script_usec : int = 0;
var _api_depth : int = 0;
# Arbitrary diagnostic labels (game state, level, wave, ...) copied into every dump.
var profile_tags : Dictionary = {};

func set_profiling(enabled : bool) -> void :
	_profile_enabled = enabled;
	_gc.profile_enabled = enabled;
	bitmap_backend.set_profiling(enabled);
	_api_depth = 0;
	As3Object.profile_sites_enabled = enabled;
	if (enabled) :
		As3Object.profile_set_sites.clear();
		As3Object.profile_set_classes.clear();
		As3Object.profile_set_fields.clear();

func set_profile_tag(key : String, value : Variant) -> void :
	profile_tags[key] = value;

func clear_profile_tags() -> void :
	profile_tags.clear();

## Starts timing for one AS3-facing BitmapData call. Returns the start timestamp
## for api_end(), or 0 when nested inside another AS3-facing call.
func api_begin() -> int :
	if (!_profile_enabled) :
		return 0;
	_api_depth += 1;
	return Time.get_ticks_usec() if _api_depth == 1 else 0;

func api_end(method : String, started : int) -> void :
	if (!_profile_enabled) :
		return;
	_api_depth = maxi(0, _api_depth - 1);
	if (started == 0) :
		return;
	var elapsed : int = Time.get_ticks_usec() - started;
	_profile_api_usec += elapsed;
	var entry : Dictionary = _profile_api.get(method, {});
	if (entry.is_empty()) :
		entry = {"usec": 0, "calls": 0};
		_profile_api[method] = entry;
	entry.usec = int(entry.usec) + elapsed;
	entry.calls = int(entry.calls) + 1;

func get_profile_snapshot() -> Dictionary :
	var bitmap : Dictionary = bitmap_backend.get_profile_snapshot();
	var backend_usec : int = int(bitmap.get("cpu_usec", 0)) + int(bitmap.get("submit_usec", 0)) + int(bitmap.get("readback_usec", 0));
	return {
		"avm_usec": _profile_avm_usec,
		# Time spent inside AS3-facing BitmapData methods, including argument
		# conversion and the backend work they trigger.
		"api_usec": _profile_api_usec, "api": _profile_api.duplicate(true),
		# Portion of api_usec that is not the bitmap backend: argument conversion,
		# type checks and call protocol.
		"api_overhead": maxi(0, _profile_api_usec - backend_usec),
		# Everything else that ran inside run_frame(): pure ActionScript, event
		# dispatch and runtime dispatch. GC runs in finish_update(), never here.
		"script_usec": maxi(0, _profile_avm_usec - _profile_api_usec),
		"dispatch_usec": _profile_dispatch_usec, "frame_script_usec": _profile_frame_script_usec,
		"mark_usec": _gc.mark_usec, "sweep_usec": _gc.sweep_usec, "sweep_count": _gc.sweep_count,
		"minor_count": _gc.minor_count, "major_count": _gc.major_count, "reclaimed_rc": _gc.reclaimed_rc,
		"young_ids": _gc.young_count(), "old_ids": _gc.old_count(),
		"allocations": _gc.total_allocations,
		"registered_ids": _gc.registered_count(), "last_survivors": _gc.last_survivors,
		"last_unlinked": _gc.last_unlinked, "gc_top": _gc.top_classes.duplicate(true),
		"gc_top_stride": _gc.top_classes_stride,
		"dynamic": {"get": As3Object.profile_gets, "set": As3Object.profile_sets,
			"call": As3Object.profile_calls},
		"set_sites": As3Object.profile_set_sites.duplicate(true),
		"set_classes": As3Object.profile_set_classes.duplicate(true),
		"set_fields": As3Object.profile_set_fields.duplicate(true),
		"host": {"frame_targets": _frame_targets.size(), "frame_scripts": _frame_scripts.size(),
			"class_statics": _class_statics.size(), "loaded_films": _loaded_films.size()},
		"bitmap": bitmap,
	};

## Cumulative snapshot plus the host-level fields (updates/fps/tags/objects).
func _profile_full() -> Dictionary :
	var snapshot : Dictionary = get_profile_snapshot();
	snapshot["updates"] = _profile_updates;
	snapshot["fps"] = Engine.get_frames_per_second();
	snapshot["godot_objects"] = Performance.get_monitor(Performance.OBJECT_COUNT);
	snapshot["tags"] = profile_tags.duplicate();
	return snapshot;

## Returns everything that changed since the previous call, so callers never have
## to subtract cumulative counters by hand. Safe to use independently of the
## SWF_AOT_PROFILE dump (each keeps its own baseline).
func take_profile_window() -> Dictionary :
	var current : Dictionary = _profile_full();
	var window : Dictionary = _profile_window(current, _profile_last);
	_profile_last = current.duplicate(true);
	return window;

static func _diff_counters(current : Dictionary, baseline : Dictionary) -> Dictionary :
	var out : Dictionary = {};
	for key : Variant in current :
		var value : Variant = current[key];
		var before : Variant = baseline.get(key, null);
		if (value is Dictionary && before is Dictionary) :
			out[key] = _diff_counters(value, before);
		elif (value is int) :
			out[key] = int(value) - (int(before) if before != null else 0);
		elif (value is float) :
			out[key] = float(value) - (float(before) if before != null else 0.0);
		else :
			out[key] = value;
	return out;

## Turns a counter diff into a descending Top N list. `label` names the key
## inside each entry (site / class / field).
static func _top_counts(diff : Dictionary, divisor : int, label : String, limit : int = 10) -> Array :
	var out : Array = [];
	for item : Variant in diff :
		var calls : int = int(diff[item]);
		if (calls > 0) :
			var entry : Dictionary = {"calls": calls, "per_update": int(calls / divisor)};
			entry[label] = String(item);
			out.append(entry);
	out.sort_custom(func(a : Dictionary, b : Dictionary) -> bool : return int(a["calls"]) > int(b["calls"]));
	if (out.size() > limit) :
		out.resize(limit);
	return out;

func _profile_window(current : Dictionary, baseline : Dictionary) -> Dictionary :
	var updates : int = int(current.get("updates", 0)) - int(baseline.get("updates", 0));
	var window : Dictionary = {"updates": updates};
	for key : String in PROFILE_WINDOW_SCALARS :
		window[key] = int(current.get(key, 0)) - int(baseline.get(key, 0));
	window["bitmap"] = _diff_counters(current.get("bitmap", {}), baseline.get("bitmap", {}));
	window["api"] = _diff_counters(current.get("api", {}), baseline.get("api", {}));
	window["dynamic"] = _diff_counters(current.get("dynamic", {}), baseline.get("dynamic", {}));
	var divisor : int = maxi(1, updates);
	var set_sites : Dictionary = _diff_counters(current.get("set_sites", {}), baseline.get("set_sites", {}));
	window["set_top"] = _top_counts(set_sites, divisor, "site");
	window["set_classes_top"] = _top_counts(_diff_counters(current.get("set_classes", {}),
		baseline.get("set_classes", {})), divisor, "class");
	window["set_fields_top"] = _top_counts(_diff_counters(current.get("set_fields", {}),
		baseline.get("set_fields", {})), divisor, "field");
	var bitmap_window : Dictionary = window["bitmap"];
	window["api_split"] = {
		"total_usec": int(window["api_usec"]),
		"overhead_usec": int(window["api_overhead"]),
		"methods": window["api"],
		"bitmap": {
			"submit_usec": int(bitmap_window.get("submit_usec", 0)),
			"cpu_usec": int(bitmap_window.get("cpu_usec", 0)),
			"forced_draw_usec": int(bitmap_window.get("forced_draw_usec", 0)),
			"forced_draws": int(bitmap_window.get("forced_draws", 0)),
			"readback_usec": int(bitmap_window.get("readback_usec", 0)),
			"readbacks": int(bitmap_window.get("readbacks", 0)),
			"software_usec": int(bitmap_window.get("software_usec", 0)),
			"software_pixels": int(bitmap_window.get("software_pixels", 0)),
		},
		"per_update": {
			"total_usec": int(window["api_usec"] / divisor),
			"overhead_usec": int(window["api_overhead"] / divisor),
			"submit_usec": int(bitmap_window.get("submit_usec", 0) / divisor),
			"cpu_usec": int(bitmap_window.get("cpu_usec", 0) / divisor),
			"forced_draw_usec": int(bitmap_window.get("forced_draw_usec", 0) / divisor),
			"readback_usec": int(bitmap_window.get("readback_usec", 0) / divisor),
			"software_usec": int(bitmap_window.get("software_usec", 0) / divisor),
		},
	};
	window["per_update"] = {
		"avm_usec": int(window["avm_usec"] / divisor),
		"api_usec": int(window["api_usec"] / divisor),
		"api_overhead": int(window["api_overhead"] / divisor),
		"script_usec": int(window["script_usec"] / divisor),
		"dispatch_usec": int(window["dispatch_usec"] / divisor),
		"frame_script_usec": int(window["frame_script_usec"] / divisor),
		"mark_usec": int(window["mark_usec"] / divisor),
		"quads": int(window["bitmap"].get("quads", 0) / divisor),
		"allocations": int(window["allocations"] / divisor),
	};
	window["now"] = {
		"updates": int(current.get("updates", 0)), "fps": current.get("fps", 0.0),
		"registered_ids": int(current.get("registered_ids", 0)),
		"young_ids": int(current.get("young_ids", 0)),
		"old_ids": int(current.get("old_ids", 0)),
		"reclaimed_rc": int(current.get("reclaimed_rc", 0)),
		"minor_count": int(current.get("minor_count", 0)),
		"major_count": int(current.get("major_count", 0)),
		"last_survivors": int(current.get("last_survivors", 0)),
		"last_unlinked": int(current.get("last_unlinked", 0)),
		"allocations": int(current.get("allocations", 0)),
		"godot_objects": int(current.get("godot_objects", 0)),
		"gc_top": current.get("gc_top", []),
		"gc_top_stride": int(current.get("gc_top_stride", 1)),
		"host": current.get("host", {}),
	};
	window["tags"] = current.get("tags", {});
	return window;

func run_frame(frame : int, trace_output : Callable) -> Error :
	var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
	var status : Error = _execute(_run_frame.bind(frame, trace_output));
	if (_profile_enabled) : _profile_avm_usec += Time.get_ticks_usec() - started;
	return status;

func _run_frame(frame : int, trace_output : Callable) -> Error :
	trace_cb = trace_output;
	_virtual_ms_f += 1000.0 / maxf(1.0, _film_frame_rate);
	virtual_ms = roundi(_virtual_ms_f);
	reset_watchdog();
	_advance_timers();
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	_advance_movie_clips();
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	_broadcast_frame("enterFrame");
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	if (_frame_scripts.has(frame)) :
		var cb : Callable = _frame_scripts[frame];
		if (cb.is_valid()) :
			var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
			cb.call();
			if (_profile_enabled) :
				_profile_frame_script_usec += Time.get_ticks_usec() - started;
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	_broadcast_frame("exitFrame");
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	return OK;

func register_movie_clip(mc : As3Display.As3MovieClip) -> void :
	_movie_clips.append(weakref(mc));

func _advance_movie_clips() -> void :
	var i : int = 0;
	while i < _movie_clips.size() :
		var obj : Variant = _movie_clips[i].get_ref();
		if (obj == null) :
			_movie_clips.remove_at(i);
			continue;
		if (obj != document) :
			(obj as As3Display.As3MovieClip).advance_timeline();
		if (timed_out || has_exc) :
			break;
		i += 1;

func register_timer(delay_ms : float, once : bool, cb : Callable, args : Array = []) -> int :
	var id : int = _next_timer_id;
	_next_timer_id += 1;
	var d : int = maxi(1, roundi(delay_ms));
	_timers[id] = {"delay": d, "next_ms": virtual_ms + d, "once": once, "cb": cb, "args": args};
	return id;

func cancel_timer(id : int) -> void :
	_timers.erase(id);

func set_timeout(cb : Callable, delay_ms : float, args : Array = []) -> int :
	return register_timer(delay_ms, true, cb, args);

func set_interval(cb : Callable, delay_ms : float, args : Array = []) -> int :
	return register_timer(delay_ms, false, cb, args);

func _advance_timers() -> void :
	if (_timers.is_empty()) :
		return;
	var ids : Array = _timers.keys();
	for id : int in ids :
		if (!_timers.has(id)) :
			continue;
		var entry : Dictionary = _timers[id];
		if (virtual_ms < int(entry.next_ms)) :
			continue;
		var cb : Callable = entry.cb;
		var args : Array = entry.args;
		if (entry.once) :
			_timers.erase(id);
		else :
			entry.next_ms = virtual_ms + int(entry.delay);
		if (cb.is_valid()) :
			if (args.is_empty()) :
				cb.call();
			else :
				cb.callv(args);
		if (timed_out || has_exc) :
			break;

func start_drag(target : As3Display.As3DisplayObject, lock_center : bool = false, bounds : Variant = null) -> void :
	_drag_target = target;
	_drag_bounds = bounds if bounds is As3Geom.As3Rectangle else null;
	if (target != null && stage != null) :
		if (lock_center) :
			_drag_offset = Vector2.ZERO;
		else :
			var parent_obj : Variant = target._g_parent();
			var mouse_in_parent : Vector2 = Vector2(stage.f_mouseX, stage.f_mouseY);
			if (parent_obj is As3Display.As3DisplayObject) :
				mouse_in_parent = (parent_obj as As3Display.As3DisplayObject).global_to_local_matrix() * mouse_in_parent;
			_drag_offset = Vector2(target.f_x, target.f_y) - mouse_in_parent;

func stop_drag() -> void :
	_drag_target = null;
	_drag_bounds = null;

func stop_all_sounds() -> void :
	for cid : int in _audio_channels.keys() :
		var ref : WeakRef = _audio_channels[cid];
		var ch : Variant = ref.get_ref() if ref != null else null;
		if (ch is As3Data.As3SoundChannel) :
			(ch as As3Data.As3SoundChannel).m_stop();
		else :
			queue_audio_stop(cid);
	_audio_channels.clear();

func _broadcast_frame(type : String) -> void :
	var started : int = Time.get_ticks_usec() if _profile_enabled else 0;
	var ev := As3Display.As3Event.new(type);
	if (stage != null) :
		stage.m_dispatchEvent(ev);
	var i : int = 0;
	while i < _frame_targets.size() :
		var obj : Variant = _frame_targets[i].get_ref();
		if (obj == null) :
			_frame_targets.remove_at(i);
			continue;
		(obj as As3Display.As3EventDispatcher).m_dispatchEvent(ev);
		if (timed_out || has_exc) :
			break;
		i += 1;
	if (_profile_enabled) :
		_profile_dispatch_usec += Time.get_ticks_usec() - started;

func finish_update() -> void :
	if (_execution_depth == 0) :
		_gc.update([stage, document, _class_statics, _class_factories, _shared_objects, _pending_loads,
			_frame_scripts, _pressed_target, exc_val]);
		if (_profile_enabled) :
			_profile_updates += 1;
		if (_profile_log && _profile_updates > 0 && _profile_updates % 120 == 0) :
			var full : Dictionary = _profile_full();
			var window : Dictionary = _profile_window(full, _profile_dump_last);
			_profile_dump_last = full.duplicate(true);
			# The full per-site table is only needed as the next window baseline;
			# keep the printed dump compact by emitting just the window top 10.
			full.erase("set_sites");
			full.erase("set_classes");
			full.erase("set_fields");
			full["window"] = window;
			print("SWF AOT profile ", JSON.stringify(full));
			print("SWF AOT hot ", JSON.stringify({"set_top": window["set_top"],
				"set_classes_top": window["set_classes_top"],
				"set_fields_top": window["set_fields_top"],
				"api_split": window["api_split"]}));

func clear_pointer() -> void :
	if (_hovered_target is As3Display.As3SimpleButton) :
		(_hovered_target as As3Display.As3SimpleButton).set_button_state("up");
	_pressed_target = null;
	_hovered_target = null;

func pointer(point : Vector2, pressed : int, trace_output : Callable) -> Error :
	return _execute(_pointer.bind(point, pressed, trace_output));

func _pointer(point : Vector2, pressed : int, trace_output : Callable) -> Error :
	trace_cb = trace_output;
	if (!point.is_finite()) :
		if (pressed >= 0) : _pressed_target = null;
		return OK;
	reset_watchdog();
	stage.f_mouseX = point.x;
	stage.f_mouseY = point.y;
	if (_drag_target != null) :
		var parent_obj : Variant = _drag_target._g_parent();
		var pos : Vector2 = point;
		if (parent_obj is As3Display.As3DisplayObject) :
			pos = (parent_obj as As3Display.As3DisplayObject).global_to_local_matrix() * pos;
		pos += _drag_offset;
		if (_drag_bounds is As3Geom.As3Rectangle) :
			var br : As3Geom.As3Rectangle = _drag_bounds;
			pos.x = clampf(pos.x, br.f_x, br.f_x + br.f_width);
			pos.y = clampf(pos.y, br.f_y, br.f_y + br.f_height);
		_drag_target._s_x(pos.x);
		_drag_target._s_y(pos.y);
	var hit : As3Display.As3DisplayObject = document._hit_test(point, 0) if document != null else null;
	if (hit == null) :
		hit = document;
	var down : bool = pressed == 1 || (pressed < 0 && _pressed_target != null);
	if (hit != _hovered_target) :
		if (_hovered_target != null) :
			if (_hovered_target is As3Display.As3SimpleButton) :
				(_hovered_target as As3Display.As3SimpleButton).set_button_state("up");
			_dispatch_mouse(_hovered_target, "mouseOut", point, down);
			_dispatch_mouse(_hovered_target, "rollOut", point, down, false);
		_hovered_target = hit;
		if (_hovered_target != null) :
			if (_hovered_target is As3Display.As3SimpleButton) :
				(_hovered_target as As3Display.As3SimpleButton).set_button_state("down" if down else "over");
			_dispatch_mouse(_hovered_target, "mouseOver", point, down);
			_dispatch_mouse(_hovered_target, "rollOver", point, down, false);
	if (hit is As3Display.As3SimpleButton) :
		(hit as As3Display.As3SimpleButton).set_button_state("down" if down else "over");
	var ev_type : String = "mouseMove" if pressed < 0 else ("mouseDown" if pressed == 1 else "mouseUp");
	_dispatch_mouse(hit, ev_type, point, down);
	if (pressed == 1) :
		_pressed_target = hit;
	elif (pressed == 0) :
		var clicked : bool = hit != null && hit == _pressed_target;
		_pressed_target = null;
		if (clicked) :
			_dispatch_mouse(hit, "click", point, false);
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	return OK;

func _dispatch_mouse(target : As3Display.As3DisplayObject, type : String, point : Vector2, down : bool, bubbles : bool = true) -> void :
	var ev := As3Display.As3Event.new(type, bubbles);
	ev.f_stageX = point.x;
	ev.f_stageY = point.y;
	var local_pt : Vector2 = target.global_to_local_matrix() * point if target != null else point;
	ev.f_localX = local_pt.x;
	ev.f_localY = local_pt.y;
	ev.f_buttonDown = down;
	var dispatcher : As3Display.As3EventDispatcher = target if target != null else stage;
	dispatcher.m_dispatchEvent(ev);

func key(code : int, character : int, pressed : bool, shift : bool, control : bool, alt : bool, trace_output : Callable) -> Error :
	return _execute(_key.bind(code, character, pressed, shift, control, alt, trace_output));

func _key(code : int, character : int, pressed : bool, shift : bool, control : bool, alt : bool, trace_output : Callable) -> Error :
	trace_cb = trace_output;
	reset_watchdog();
	var ev := As3Display.As3Event.new("keyDown" if pressed else "keyUp");
	ev.f_keyCode = code;
	ev.f_charCode = character;
	ev.f_shiftKey = shift;
	ev.f_ctrlKey = control;
	ev.f_altKey = alt;
	stage.m_dispatchEvent(ev);
	if (timed_out) : return ERR_TIMEOUT;
	if (has_exc) : return FAILED;
	return OK;

func render_commands() -> Array[Dictionary] :
	var out : Array[Dictionary] = [];
	if (document != null) :
		document._collect_render(Transform2D.IDENTITY, Color.WHITE, Color(0, 0, 0, 0), 0, out);
	return out;

static func _decode_flash_utf8(bytes : PackedByteArray) -> String :
	var chars := PackedStringArray();
	var i : int = 0;
	var n : int = bytes.size();
	while i < n :
		var b : int = bytes[i];
		if (b < 0x80) :
			var start : int = i;
			while i < n && bytes[i] < 0x80 :
				i += 1;
			chars.append(bytes.slice(start, i).get_string_from_ascii());
		elif (b >= 0xc2 && b <= 0xdf && i + 1 < n && (bytes[i + 1] & 0xc0) == 0x80) :
			chars.append(bytes.slice(i, i + 2).get_string_from_utf8());
			i += 2;
		elif (b >= 0xe0 && b <= 0xef && i + 2 < n && (bytes[i + 1] & 0xc0) == 0x80 && (bytes[i + 2] & 0xc0) == 0x80) :
			chars.append(bytes.slice(i, i + 3).get_string_from_utf8());
			i += 3;
		else :
			chars.append(char(b));
			i += 1;
	return "".join(chars);
