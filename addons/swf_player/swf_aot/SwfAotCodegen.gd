@tool
class_name SwfAotCodegen extends RefCounted;

## Transpiles linked AVM2 ABC classes & method IR into typed GDScript source code.
## Features:
## - Static stack-slot register allocation (eliminates runtime stack Array append/pop)
## - Single-block straight-line emission + O(log B) binary-search block dispatch for multi-block CFG
## - Compile-time constant folding for built-in Flash enums & Math intrinsics
## - Direct static field/getter/method binding on known receiver types
## - Loop back-edge fuel watchdog instrumentation

const Abc = preload("../swf_runtime/avm2/SwfAbc.gd");
const Ir = preload("SwfAbcIr.gd");
const Linker = preload("SwfAotLinker.gd");

const BUILTIN_CONSTS : Dictionary = {
	"Math.PI": "PI",
	"Math.E": "2.718281828459045",
	"Math.LN2": "0.6931471805599453",
	"Math.LN10": "2.302585092994046",
	"Math.SQRT2": "1.4142135623730951",
	"Math.SQRT1_2": "0.7071067811865476",
	"flash.display.BitmapDataChannel.RED": "1",
	"flash.display.BitmapDataChannel.GREEN": "2",
	"flash.display.BitmapDataChannel.BLUE": "4",
	"flash.display.BitmapDataChannel.ALPHA": "8",
	"flash.events.Event.ENTER_FRAME": "\"enterFrame\"",
	"flash.events.Event.EXIT_FRAME": "\"exitFrame\"",
	"flash.events.Event.COMPLETE": "\"complete\"",
	"flash.events.Event.ADDED_TO_STAGE": "\"addedToStage\"",
	"flash.events.Event.REMOVED_FROM_STAGE": "\"removedFromStage\"",
	"flash.events.Event.ADDED": "\"added\"",
	"flash.events.Event.REMOVED": "\"removed\"",
	"flash.events.Event.INIT": "\"init\"",
	"flash.events.Event.ACTIVATE": "\"activate\"",
	"flash.events.Event.DEACTIVATE": "\"deactivate\"",
	"flash.events.Event.MOUSE_LEAVE": "\"mouseLeave\"",
	"flash.events.Event.SOUND_COMPLETE": "\"soundComplete\"",
	"flash.events.Event.CHANGE": "\"change\"",
	"flash.events.MouseEvent.CLICK": "\"click\"",
	"flash.events.MouseEvent.DOUBLE_CLICK": "\"doubleClick\"",
	"flash.events.MouseEvent.MOUSE_DOWN": "\"mouseDown\"",
	"flash.events.MouseEvent.MOUSE_UP": "\"mouseUp\"",
	"flash.events.MouseEvent.MOUSE_MOVE": "\"mouseMove\"",
	"flash.events.MouseEvent.MOUSE_OVER": "\"mouseOver\"",
	"flash.events.MouseEvent.MOUSE_OUT": "\"mouseOut\"",
	"flash.events.MouseEvent.MOUSE_WHEEL": "\"mouseWheel\"",
	"flash.events.MouseEvent.ROLL_OVER": "\"rollOver\"",
	"flash.events.MouseEvent.ROLL_OUT": "\"rollOut\"",
	"flash.events.KeyboardEvent.KEY_DOWN": "\"keyDown\"",
	"flash.events.KeyboardEvent.KEY_UP": "\"keyUp\"",
	"flash.events.IOErrorEvent.IO_ERROR": "\"ioError\"",
	"flash.events.SecurityErrorEvent.SECURITY_ERROR": "\"securityError\"",
	"flash.events.ProgressEvent.PROGRESS": "\"progress\"",
	"flash.display.StageScaleMode.NO_SCALE": "\"noScale\"",
	"flash.display.StageScaleMode.SHOW_ALL": "\"showAll\"",
	"flash.display.StageScaleMode.EXACT_FIT": "\"exactFit\"",
	"flash.display.StageScaleMode.NO_BORDER": "\"noBorder\"",
	"flash.display.StageAlign.TOP_LEFT": "\"TL\"",
	"flash.display.StageQuality.LOW": "\"low\"",
	"flash.display.StageQuality.MEDIUM": "\"medium\"",
	"flash.display.StageQuality.HIGH": "\"high\"",
	"flash.display.StageQuality.BEST": "\"best\"",
	"flash.text.TextFieldAutoSize.LEFT": "\"left\"",
	"flash.text.TextFieldAutoSize.CENTER": "\"center\"",
	"flash.text.TextFieldAutoSize.RIGHT": "\"right\"",
	"flash.text.TextFieldAutoSize.NONE": "\"none\"",
	"flash.text.TextFieldType.DYNAMIC": "\"dynamic\"",
	"flash.text.TextFieldType.INPUT": "\"input\"",
	"flash.text.TextFormatAlign.LEFT": "\"left\"",
	"flash.text.TextFormatAlign.CENTER": "\"center\"",
	"flash.text.TextFormatAlign.RIGHT": "\"right\"",
	"flash.net.URLLoaderDataFormat.TEXT": "\"text\"",
	"flash.net.URLLoaderDataFormat.BINARY": "\"binary\"",
	"flash.net.URLLoaderDataFormat.VARIABLES": "\"variables\"",
	"flash.events.EventPhase.CAPTURING_PHASE": "1",
	"flash.events.EventPhase.AT_TARGET": "2",
	"flash.events.EventPhase.BUBBLING_PHASE": "3",
	"flash.events.TimerEvent.TIMER": "\"timer\"",
	"flash.events.TimerEvent.TIMER_COMPLETE": "\"timerComplete\"",
	"flash.utils.Endian.BIG_ENDIAN": "\"bigEndian\"",
	"flash.utils.Endian.LITTLE_ENDIAN": "\"littleEndian\"",
	"flash.utils.CompressionAlgorithm.ZLIB": "\"zlib\"",
	"flash.utils.CompressionAlgorithm.DEFLATE": "\"deflate\"",
	"flash.utils.CompressionAlgorithm.LZMA": "\"lzma\"",
	"flash.filters.BitmapFilterQuality.LOW": "1",
	"flash.filters.BitmapFilterQuality.MEDIUM": "2",
	"flash.filters.BitmapFilterQuality.HIGH": "3",
	"flash.filters.BitmapFilterType.INNER": "\"inner\"",
	"flash.filters.BitmapFilterType.OUTER": "\"outer\"",
	"flash.filters.BitmapFilterType.FULL": "\"full\"",
	"flash.filters.DisplacementMapFilterMode.WRAP": "\"wrap\"",
	"flash.filters.DisplacementMapFilterMode.CLAMP": "\"clamp\"",
	"flash.filters.DisplacementMapFilterMode.IGNORE": "\"ignore\"",
	"flash.filters.DisplacementMapFilterMode.COLOR": "\"color\"",
	"flash.display.BlendMode.NORMAL": "\"normal\"",
	"flash.display.BlendMode.LAYER": "\"layer\"",
	"flash.display.BlendMode.MULTIPLY": "\"multiply\"",
	"flash.display.BlendMode.SCREEN": "\"screen\"",
	"flash.display.BlendMode.LIGHTEN": "\"lighten\"",
	"flash.display.BlendMode.DARKEN": "\"darken\"",
	"flash.display.BlendMode.DIFFERENCE": "\"difference\"",
	"flash.display.BlendMode.ADD": "\"add\"",
	"flash.display.BlendMode.SUBTRACT": "\"subtract\"",
	"flash.display.BlendMode.INVERT": "\"invert\"",
	"flash.display.BlendMode.ALPHA": "\"alpha\"",
	"flash.display.BlendMode.ERASE": "\"erase\"",
	"flash.display.BlendMode.OVERLAY": "\"overlay\"",
	"flash.display.BlendMode.HARDLIGHT": "\"hardlight\"",
	"flash.display.GradientType.LINEAR": "\"linear\"",
	"flash.display.GradientType.RADIAL": "\"radial\"",
	"flash.display.SpreadMethod.PAD": "\"pad\"",
	"flash.display.SpreadMethod.REFLECT": "\"reflect\"",
	"flash.display.SpreadMethod.REPEAT": "\"repeat\"",
	"flash.display.InterpolationMethod.RGB": "\"rgb\"",
	"flash.display.InterpolationMethod.LINEAR_RGB": "\"linearRGB\"",
	"flash.display.CapsStyle.ROUND": "\"round\"",
	"flash.display.CapsStyle.NONE": "\"none\"",
	"flash.display.CapsStyle.SQUARE": "\"square\"",
	"flash.display.JointStyle.ROUND": "\"round\"",
	"flash.display.JointStyle.BEVEL": "\"bevel\"",
	"flash.display.JointStyle.MITER": "\"miter\"",
	"flash.display.LineScaleMode.NORMAL": "\"normal\"",
	"flash.display.LineScaleMode.VERTICAL": "\"vertical\"",
	"flash.display.LineScaleMode.HORIZONTAL": "\"horizontal\"",
	"flash.display.LineScaleMode.NONE": "\"none\"",
	"flash.display.GraphicsPathCommand.NO_OP": "0",
	"flash.display.GraphicsPathCommand.MOVE_TO": "1",
	"flash.display.GraphicsPathCommand.LINE_TO": "2",
	"flash.display.GraphicsPathCommand.CURVE_TO": "3",
	"flash.display.GraphicsPathCommand.WIDE_MOVE_TO": "4",
	"flash.display.GraphicsPathCommand.WIDE_LINE_TO": "5",
	"flash.display.GraphicsPathCommand.CUBIC_CURVE_TO": "6",
	"flash.display.GraphicsPathWinding.EVEN_ODD": "\"evenOdd\"",
	"flash.display.GraphicsPathWinding.NON_ZERO": "\"nonZero\"",
	"flash.display.PixelSnapping.AUTO": "\"auto\"",
	"flash.display.PixelSnapping.ALWAYS": "\"always\"",
	"flash.display.PixelSnapping.NEVER": "\"never\"",
	"flash.display.StageDisplayState.NORMAL": "\"normal\"",
	"flash.display.StageDisplayState.FULL_SCREEN": "\"fullScreen\"",
	"flash.display.StageDisplayState.FULL_SCREEN_INTERACTIVE": "\"fullScreenInteractive\"",
	"Number.MAX_VALUE": "1.7976931348623157e308",
	"Number.NaN": "NAN",
	"Number.POSITIVE_INFINITY": "INF",
	"Number.NEGATIVE_INFINITY": "-INF",
	"int.MAX_VALUE": "2147483647",
	"int.MIN_VALUE": "-2147483648",
	"uint.MAX_VALUE": "4294967295",
	"uint.MIN_VALUE": "0",
};

const BUILTIN_TRAITS : Dictionary = {
	"flash.geom.Point": {
		"gd": "As3Geom.As3Point",
		"slots": {"x": "Number", "y": "Number"},
		"getters": {"length": "Number"},
		"setters": {},
		"methods": {
			"clone": {"argc": 0, "ret": "flash.geom.Point", "params": []},
			"offset": {"argc": 2, "ret": "", "params": ["Number", "Number"]},
			"add": {"argc": 1, "ret": "flash.geom.Point", "params": ["*"]},
			"subtract": {"argc": 1, "ret": "flash.geom.Point", "params": ["*"]},
			"equals": {"argc": 1, "ret": "Boolean", "params": ["*"]},
			"normalize": {"argc": 1, "ret": "", "params": ["Number"]},
		},
	},
	"flash.geom.Rectangle": {
		"gd": "As3Geom.As3Rectangle",
		"slots": {"x": "Number", "y": "Number", "width": "Number", "height": "Number"},
		"getters": {"left": "Number", "top": "Number", "right": "Number", "bottom": "Number",
			"topLeft": "flash.geom.Point", "bottomRight": "flash.geom.Point", "size": "flash.geom.Point"},
		"setters": {"left": "Number", "top": "Number", "right": "Number", "bottom": "Number"},
		"methods": {
			"clone": {"argc": 0, "ret": "flash.geom.Rectangle", "params": []},
			"isEmpty": {"argc": 0, "ret": "Boolean", "params": []},
			"setEmpty": {"argc": 0, "ret": "", "params": []},
			"offset": {"argc": 2, "ret": "", "params": ["Number", "Number"]},
			"offsetPoint": {"argc": 1, "ret": "", "params": ["*"]},
			"inflate": {"argc": 2, "ret": "", "params": ["Number", "Number"]},
			"contains": {"argc": 2, "ret": "Boolean", "params": ["Number", "Number"]},
			"containsPoint": {"argc": 1, "ret": "Boolean", "params": ["*"]},
			"intersects": {"argc": 1, "ret": "Boolean", "params": ["*"]},
			"intersection": {"argc": 1, "ret": "flash.geom.Rectangle", "params": ["*"]},
			"union": {"argc": 1, "ret": "flash.geom.Rectangle", "params": ["*"]},
			"equals": {"argc": 1, "ret": "Boolean", "params": ["*"]},
		},
	},
	"flash.geom.Matrix": {
		"gd": "As3Geom.As3Matrix",
		"slots": {"a": "Number", "b": "Number", "c": "Number", "d": "Number", "tx": "Number", "ty": "Number"},
		"getters": {},
		"setters": {},
		"methods": {
			"identity": {"argc": 0, "ret": "", "params": []},
			"clone": {"argc": 0, "ret": "flash.geom.Matrix", "params": []},
			"translate": {"argc": 2, "ret": "", "params": ["Number", "Number"]},
			"scale": {"argc": 2, "ret": "", "params": ["Number", "Number"]},
			"rotate": {"argc": 1, "ret": "", "params": ["Number"]},
			"concat": {"argc": 1, "ret": "", "params": ["*"]},
			"invert": {"argc": 0, "ret": "", "params": []},
			"transformPoint": {"argc": 1, "ret": "flash.geom.Point", "params": ["*"]},
			"deltaTransformPoint": {"argc": 1, "ret": "flash.geom.Point", "params": ["*"]},
			"createBox": {"argc": 5, "ret": "", "params": ["Number", "Number", "Number", "Number", "Number"]},
		},
	},
	"flash.geom.ColorTransform": {
		"gd": "As3Geom.As3ColorTransform",
		"slots": {
			"redMultiplier": "Number", "greenMultiplier": "Number", "blueMultiplier": "Number", "alphaMultiplier": "Number",
			"redOffset": "Number", "greenOffset": "Number", "blueOffset": "Number", "alphaOffset": "Number",
		},
		"getters": {},
		"setters": {},
		"methods": {
			"concat": {"argc": 1, "ret": "", "params": ["*"]},
		},
	},
	"flash.display.BitmapData": {
		"gd": "As3Display.As3BitmapData",
		"slots": {},
		"getters": {"width": "int", "height": "int", "transparent": "Boolean", "rect": "flash.geom.Rectangle"},
		"setters": {},
		"methods": {
			"copyPixels": {"argc": 6, "ret": "", "params": ["*", "*", "*", "*", "*", "*"]},
			"draw": {"argc": 6, "ret": "", "params": ["*", "*", "*", "*", "*", "*"]},
			"fillRect": {"argc": 2, "ret": "", "params": ["*", "*"]},
			"colorTransform": {"argc": 2, "ret": "", "params": ["*", "*"]},
			"copyChannel": {"argc": 5, "ret": "", "params": ["*", "*", "*", "*", "*"]},
			"lock": {"argc": 0, "ret": "", "params": []},
			"unlock": {"argc": 1, "ret": "", "params": ["*"]},
			"dispose": {"argc": 0, "ret": "", "params": []},
			"getPixel": {"argc": 2, "ret": "uint", "params": ["*", "*"]},
			"getPixel32": {"argc": 2, "ret": "uint", "params": ["*", "*"]},
			"setPixel": {"argc": 3, "ret": "", "params": ["*", "*", "*"]},
			"setPixel32": {"argc": 3, "ret": "", "params": ["*", "*", "*"]},
			"drawWithQuality": {"argc": 7, "ret": "", "params": ["*", "*", "*", "*", "*", "*", "*"]},
		},
	},
	"flash.display.DisplayObject": {
		"gd": "As3Display.As3DisplayObject",
		"slots": {"alpha": "Number", "name": "String"},
		"getters": {"x": "Number", "y": "Number", "visible": "Boolean", "parent": "", "stage": "flash.display.Stage",
			"root": "", "mouseX": "Number", "mouseY": "Number", "width": "Number", "height": "Number", "filters": ""},
		"setters": {"x": "Number", "y": "Number", "visible": "Boolean", "filters": "*"},
		"methods": {},
	},
	"flash.display.InteractiveObject": {
		"gd": "As3Display.As3DisplayObject",
		"super": "flash.display.DisplayObject",
		"slots": {}, "getters": {}, "setters": {}, "methods": {},
	},
	"flash.display.DisplayObjectContainer": {
		"gd": "As3Display.As3DisplayObjectContainer",
		"super": "flash.display.DisplayObject",
		"slots": {},
		"getters": {"numChildren": "int"},
		"setters": {},
		"methods": {
			"addChild": {"argc": 1, "ret": "flash.display.DisplayObject", "params": ["*"]},
			"removeChild": {"argc": 1, "ret": "flash.display.DisplayObject", "params": ["*"]},
			"getChildAt": {"argc": 1, "ret": "flash.display.DisplayObject", "params": ["int"]},
		},
	},
	"flash.display.Sprite": {
		"gd": "As3Display.As3Sprite",
		"super": "flash.display.DisplayObjectContainer",
		"slots": {"buttonMode": "Boolean", "useHandCursor": "Boolean"},
		"getters": {"graphics": ""},
		"setters": {},
		"methods": {},
	},
	"flash.display.MovieClip": {
		"gd": "As3Display.As3MovieClip",
		"super": "flash.display.Sprite",
		"slots": {}, "getters": {}, "setters": {},
		"methods": {"stop": {"argc": 0, "ret": "", "params": []}, "play": {"argc": 0, "ret": "", "params": []}},
	},
	"flash.display.Bitmap": {
		"gd": "As3Display.As3Bitmap",
		"super": "flash.display.DisplayObject",
		"slots": {"pixelSnapping": "String", "smoothing": "Boolean"},
		"getters": {"bitmapData": "flash.display.BitmapData"},
		"setters": {"bitmapData": "*"},
		"methods": {},
	},
	"flash.display.Stage": {
		"gd": "As3Display.As3Stage",
		"super": "flash.display.DisplayObjectContainer",
		"slots": {"stageWidth": "int", "stageHeight": "int", "frameRate": "Number", "mouseX": "Number", "mouseY": "Number",
			"align": "String", "scaleMode": "String", "quality": "String", "focus": "*"},
		"getters": {}, "setters": {}, "methods": {},
	},
	"Array": {
		"gd": "As3Data.As3Array",
		"slots": {},
		"getters": {"length": "int", "fixed": "Boolean"},
		"setters": {"length": "*", "fixed": "*"},
		"methods": {
			"push": {"argc": 1, "ret": "int", "params": ["*"]},
			"pop": {"argc": 0, "ret": "", "params": []},
			"shift": {"argc": 0, "ret": "", "params": []},
			"unshift": {"argc": 1, "ret": "int", "params": ["*"]},
			"indexOf": {"argc": 2, "ret": "int", "params": ["*", "int"]},
			"lastIndexOf": {"argc": 2, "ret": "int", "params": ["*", "int"]},
			"splice": {"argc": 2, "ret": "Array", "params": ["int", "int"]},
			"slice": {"argc": 2, "ret": "Array", "params": ["int", "int"]},
			"reverse": {"argc": 0, "ret": "Array", "params": []},
			"join": {"argc": 1, "ret": "String", "params": ["String"]},
		},
	},
	"__AS3__.vec.Vector": {
		"gd": "As3Data.As3Array",
		"slots": {},
		"getters": {"length": "int", "fixed": "Boolean"},
		"setters": {"length": "*", "fixed": "*"},
		"methods": {
			"push": {"argc": 1, "ret": "int", "params": ["*"]},
			"pop": {"argc": 0, "ret": "", "params": []},
			"shift": {"argc": 0, "ret": "", "params": []},
			"unshift": {"argc": 1, "ret": "int", "params": ["*"]},
			"indexOf": {"argc": 2, "ret": "int", "params": ["*", "int"]},
			"lastIndexOf": {"argc": 2, "ret": "int", "params": ["*", "int"]},
			"splice": {"argc": 2, "ret": "__AS3__.vec.Vector", "params": ["int", "int"]},
			"slice": {"argc": 2, "ret": "__AS3__.vec.Vector", "params": ["int", "int"]},
			"reverse": {"argc": 0, "ret": "__AS3__.vec.Vector", "params": []},
			"join": {"argc": 1, "ret": "String", "params": ["String"]},
		},
	},
};

var _link : Dictionary;
var _shard_classes : Dictionary = {}; # qname -> true for classes in current shard
var _errors : PackedStringArray = PackedStringArray();
var _kernel_method_cache : Dictionary = {}; # kernel module -> {method name: true}
# 诊断信息只保留少量样例：大型影片会有上千处不支持指令，逐条拼接会让
# push_warning 输出达到数 MB，既拖慢导入也淹没真正有用的报错。
const MAX_DIAGNOSTIC_SAMPLES : int = 8;

func _diagnostic() -> String :
	var samples := PackedStringArray();
	for message : String in _errors :
		if (samples.size() >= MAX_DIAGNOSTIC_SAMPLES) :
			break;
		if (!samples.has(message)) :
			samples.append(message);
	var text : String = "; ".join(samples);
	if (_errors.size() >= MAX_DIAGNOSTIC_SAMPLES) :
		text += "; ... (further errors suppressed, AOT aborted)";
	elif (_errors.size() > samples.size()) :
		text += "; ... (%d more)" % (_errors.size() - samples.size());
	return text;

func generate_module_source(link_info : Dictionary) -> Dictionary :
	_link = link_info;
	_errors.clear();
	var src : String = _emit_shard_source(_link.classes, _link.get("scripts", []));
	if (!_errors.is_empty()) :
		return {"status": ERR_UNAVAILABLE, "diagnostic": _diagnostic()};
	return {"status": OK, "source": src};

func generate_sharded_sources(link_info : Dictionary, max_classes_per_shard : int = 4) -> Dictionary :
	_link = link_info;
	_errors.clear();
	var classes : Array = _link.classes;
	var scripts : Array = _link.get("scripts", []);
	if (classes.is_empty()) :
		var s0 : String = _emit_shard_source([], scripts);
		if (!_errors.is_empty()) :
			return {"status": ERR_UNAVAILABLE, "diagnostic": _diagnostic()};
		return {"status": OK, "shard_sources": PackedStringArray([s0]), "class_to_shard": {}};

	# 1. Group classes into inheritance connected components (Union-Find) so no extends crosses shards.
	var parent_uf : Dictionary = {}; # qname -> root qname
	for desc : Dictionary in classes :
		parent_uf[desc.qname] = desc.qname;
	for desc : Dictionary in classes :
		var sup : String = desc.super_qname;
		if (parent_uf.has(sup)) :
			var ra : String = _uf_find(parent_uf, desc.qname);
			var rb : String = _uf_find(parent_uf, sup);
			if (ra != rb) :
				parent_uf[ra] = rb;

	var comp_map : Dictionary = {}; # root -> Array[Dictionary] (preserving topological order)
	var comp_order : Array[String] = [];
	for desc : Dictionary in classes :
		var root : String = _uf_find(parent_uf, desc.qname);
		if (!comp_map.has(root)) :
			comp_map[root] = [];
			comp_order.append(root);
		comp_map[root].append(desc);

	# 2. Place document class component first into Shard 0 so startup only compiles Shard 0.
	var doc_qn : String = _link.get("doc_qname", "");
	var doc_root : String = _uf_find(parent_uf, doc_qn) if (!doc_qn.is_empty() && parent_uf.has(doc_qn)) else "";
	var shards_lists : Array[Array] = [];
	if (!doc_root.is_empty()) :
		shards_lists.append(comp_map[doc_root]);
	else :
		shards_lists.append([]);

	# 3. Pack remaining connected components into balanced shards.
	var cur_shard : Array = [];
	var cur_methods : int = 0;
	for root : String in comp_order :
		if (root == doc_root) :
			continue;
		var comp : Array = comp_map[root];
		var comp_methods : int = 0;
		for d : Dictionary in comp :
			comp_methods += d.inst_methods.size() + d.static_methods.size() + d.inst_getters.size() + d.inst_setters.size() + 2;
		if (!cur_shard.is_empty() && (cur_shard.size() + comp.size() > max_classes_per_shard || cur_methods + comp_methods > 30)) :
			shards_lists.append(cur_shard);
			cur_shard = [];
			cur_methods = 0;
		cur_shard.append_array(comp);
		cur_methods += comp_methods;
	if (!cur_shard.is_empty()) :
		if (shards_lists[0].is_empty() && shards_lists.size() == 1) :
			shards_lists[0] = cur_shard;
		else :
			shards_lists.append(cur_shard);

	# 4. Emit GDScript source per shard and build qname -> shard_idx lookup.
	var shard_sources := PackedStringArray();
	var class_to_shard : Dictionary = {};
	for si : int in range(shards_lists.size()) :
		var slist : Array = shards_lists[si];
		for d : Dictionary in slist :
			class_to_shard[d.qname] = si;
		var s_scripts : Array = scripts if si == 0 else [];
		shard_sources.append(_emit_shard_source(slist, s_scripts));

	if (!_errors.is_empty()) :
		return {"status": ERR_UNAVAILABLE, "diagnostic": _diagnostic()};
	return {"status": OK, "shard_sources": shard_sources, "class_to_shard": class_to_shard};

static func _uf_find(parent_uf : Dictionary, x : String) -> String :
	var cur : String = x;
	while parent_uf[cur] != cur :
		parent_uf[cur] = parent_uf[parent_uf[cur]];
		cur = parent_uf[cur];
	return cur;

func _emit_shard_source(shard_list : Array, scripts : Array) -> String :
	_shard_classes.clear();
	for desc : Dictionary in shard_list :
		_shard_classes[desc.qname] = true;

	var lines := PackedStringArray();
	lines.append("@tool");
	lines.append("extends RefCounted");
	lines.append("");
	lines.append("var _dom : As3Domain");
	lines.append("var _statics : Dictionary = {}");
	lines.append("");

	# Emit classes in topological inheritance order
	for desc : Dictionary in shard_list :
		# 已有的错误已经决定本次 AOT 必定失败，收集够样例后立即停止生成，
		# 避免为注定回退到解释器的影片白白花掉几分钟。
		if (_errors.size() >= MAX_DIAGNOSTIC_SAMPLES) :
			break;
		_emit_class(desc, lines);

	# Emit top-level script initializers
	var dummy_desc : Dictionary = {"qname": "<script>", "super_qname": "Object",
		"inst_slots": {}, "inst_methods": {}, "inst_getters": {}, "inst_setters": {},
		"static_slots": {}, "static_methods": {}, "static_getters": {}, "static_setters": {}};
	for sc : Dictionary in scripts :
		if (_errors.size() >= MAX_DIAGNOSTIC_SAMPLES) :
			break;
		_emit_method(sc.abc, sc.init, "_sinit_%d_%d" % [sc.unit, sc.index], false, false, dummy_desc, lines, "");

	# Emit registration method
	lines.append("func register_into(dom : As3Domain) -> void :");
	lines.append("\t_dom = dom");
	for desc : Dictionary in shard_list :
		lines.append("\tvar st_%s = dom._class_statics.get(\"%s\")" % [desc.gd_name, desc.qname]);
		lines.append("\tif (st_%s == null) :" % desc.gd_name);
		lines.append("\t\tst_%s = %s.new(dom, self)" % [desc.gd_name, desc.static_gd_name]);
		lines.append("\t\tdom.register_class(\"%s\", Callable(st_%s, &\"construct\"), st_%s)" % [desc.qname, desc.gd_name, desc.gd_name]);
		lines.append("\t_statics[\"%s\"] = st_%s" % [desc.qname, desc.gd_name]);
	for sc : Dictionary in scripts :
		lines.append("\t_sinit_%d_%d()" % [sc.unit, sc.index]);
	lines.append("\tpass");
	return "\n".join(lines);

func _emit_class(desc : Dictionary, lines : PackedStringArray) -> void :
	var abc : Abc = desc.abc;
	var base_gd : String = Linker.resolve_gd_base(desc, _link.by_qname);
	var inherited_slots : Dictionary = _collect_inherited_slots(desc);

	# 1. Static holder class S_u_i
	lines.append("class %s extends As3Object:" % desc.static_gd_name);
	lines.append("\tvar _dom : As3Domain");
	lines.append("\tvar _mod : Variant");
	lines.append("\tvar _cinit_done : bool = false");
	for sname : String in desc.static_slots :
		var sinfo : Dictionary = desc.static_slots[sname];
		_append_slot_decl(abc, Linker.sanitize_ident(sname), sinfo, lines, true);
	lines.append("\tfunc _init(dom : As3Domain, mod : Variant) -> void :");
	lines.append("\t\t_dom = dom");
	lines.append("\t\t_mod = mod");
	lines.append("\tfunc _as3_class_name() -> String : return \"%s\"" % desc.qname);
	lines.append("\tfunc _gc_can_cycle() -> bool : return false");
	lines.append("\tfunc _ensure_cinit() -> void :");
	lines.append("\t\tif (_cinit_done) : return");
	lines.append("\t\t_cinit_done = true");
	lines.append("\t\t_cinit()");
	_emit_dispatch_overrides(abc, desc.static_slots, {}, desc.static_methods, desc.static_getters, desc.static_setters, desc.qname, true, lines);
	lines.append("\tfunc construct(dom : As3Domain, args : Array) -> Variant :");
	lines.append("\t\t_ensure_cinit()");
	lines.append("\t\tvar inst := %s.new()" % desc.gd_name);
	lines.append("\t\tinst._dom = dom");
	lines.append("\t\tinst._mod = _mod");
	lines.append("\t\tinst.domain = dom" if _inherits_event_dispatcher(desc) else "\t\tpass");
	lines.append("\t\tinst._as3_init(args)");
	lines.append("\t\treturn inst");

	# Emit cinit body
	_emit_method(abc, desc.cls.init, "_cinit", false, true, desc, lines, "\t");

	# Emit static methods / getters / setters
	for mname : String in desc.static_methods :
		_emit_method(abc, desc.static_methods[mname], "m_" + Linker.sanitize_ident(mname), false, true, desc, lines, "\t");
	for gname : String in desc.static_getters :
		_emit_method(abc, desc.static_getters[gname], "_g_" + Linker.sanitize_ident(gname), false, true, desc, lines, "\t");
	for stname : String in desc.static_setters :
		_emit_method(abc, desc.static_setters[stname], "_s_" + Linker.sanitize_ident(stname), false, true, desc, lines, "\t");
	lines.append("");

	# 2. Instance class C_u_i
	lines.append("class %s extends %s:" % [desc.gd_name, base_gd]);
	if (!_has_aot_ancestor(desc)) :
		lines.append("\tvar _dom : As3Domain");
		lines.append("\tvar _mod : Variant");
	for sname : String in desc.inst_slots :
		var safe : String = Linker.sanitize_ident(sname);
		if (inherited_slots.has(safe)) :
			continue;
		var sinfo : Dictionary = desc.inst_slots[sname];
		_append_slot_decl(abc, safe, sinfo, lines);
	lines.append("\tfunc _as3_class_name() -> String : return \"%s\"" % desc.qname);
	if (_is_leaf_value_class(desc)) :
		lines.append("\tfunc _gc_can_cycle() -> bool : return false");
	var iface_checks := PackedStringArray();
	for if_idx : int in desc.inst.get("interfaces", []) :
		for if_qn : String in abc.lookup_names(if_idx) :
			if (!if_qn.is_empty()) :
				iface_checks.append("type_name == %s" % _quote_str(if_qn));
	if (!iface_checks.is_empty()) :
		lines.append("\tfunc _as3_is_type(type_name : String) -> bool : return type_name == %s || %s || super._as3_is_type(type_name)" % [_quote_str(desc.qname), " || ".join(iface_checks)]);
	else :
		lines.append("\tfunc _as3_is_type(type_name : String) -> bool : return type_name == %s || super._as3_is_type(type_name)" % _quote_str(desc.qname));

	_emit_dispatch_overrides(abc, desc.inst_slots, inherited_slots, desc.inst_methods, desc.inst_getters, desc.inst_setters, desc.qname, false, lines);

	# Collect any closures (0x40 newfunction) referenced inside this class's methods
	var closures : Dictionary = {}; # method_idx -> true
	_emit_method(abc, desc.inst.init, "_as3_init", true, false, desc, lines, "\t", closures);
	for mname : String in desc.inst_methods :
		_emit_method(abc, desc.inst_methods[mname], "m_" + Linker.sanitize_ident(mname), false, false, desc, lines, "\t", closures);
	for gname : String in desc.inst_getters :
		_emit_method(abc, desc.inst_getters[gname], "_g_" + Linker.sanitize_ident(gname), false, false, desc, lines, "\t", closures);
	for stname : String in desc.inst_setters :
		_emit_method(abc, desc.inst_setters[stname], "_s_" + Linker.sanitize_ident(stname), false, false, desc, lines, "\t", closures);

	# Emit discovered closures as methods on the class
	var emitted_closures : Dictionary = {};
	var queue : Array = closures.keys();
	while !queue.is_empty() :
		var cm : int = queue.pop_back();
		if (emitted_closures.has(cm)) :
			continue;
		emitted_closures[cm] = true;
		var sub_closures : Dictionary = {};
		_emit_method(abc, cm, "_fn_%d" % cm, false, false, desc, lines, "\t", sub_closures);
		for sc : int in sub_closures :
			if (!emitted_closures.has(sc)) :
				queue.append(sc);
	lines.append("");

func _emit_dispatch_overrides(abc : Abc, slots : Dictionary, skip_slots : Dictionary,
		methods : Dictionary, getters : Dictionary, setters : Dictionary,
		qname : String, is_static : bool, lines : PackedStringArray) -> void :
	# 1. _as3_get
	var get_arms := PackedStringArray();
	var get_seen : Dictionary = {};
	for gname : String in getters :
		if (get_seen.has(gname)) : continue;
		get_seen[gname] = true;
		get_arms.append("\t\t\t%s: As3Object.profile_gets += 1; return _g_%s()" % [_quote_str(gname), Linker.sanitize_ident(gname)]);
	for sname : String in slots :
		var safe : String = Linker.sanitize_ident(sname);
		if (get_seen.has(sname) || skip_slots.has(safe)) : continue;
		get_seen[sname] = true;
		get_arms.append("\t\t\t%s: As3Object.profile_gets += 1; return f_%s" % [_quote_str(sname), safe]);
	for mname : String in methods :
		if (get_seen.has(mname)) : continue;
		get_seen[mname] = true;
		get_arms.append("\t\t\t%s: As3Object.profile_gets += 1; return As3Rt.bind_method(self, &\"m_%s\")" % [_quote_str(mname), Linker.sanitize_ident(mname)]);
	if (is_static || !get_arms.is_empty()) :
		lines.append("\tfunc _as3_get(key : Variant) -> Variant :");
		if (is_static) :
			lines.append("\t\t_ensure_cinit()");
		if (!get_arms.is_empty()) :
			lines.append("\t\tmatch key :");
			lines.append_array(get_arms);
		lines.append("\t\treturn super._as3_get(key)");

	# 2. _as3_set
	var set_arms := PackedStringArray();
	var set_seen : Dictionary = {};
	for stname : String in setters :
		if (set_seen.has(stname)) : continue;
		set_seen[stname] = true;
		set_arms.append("\t\t\t%s: As3Object.profile_sets += 1; _s_%s(val); return" % [_quote_str(stname), Linker.sanitize_ident(stname)]);
	for sname : String in slots :
		var safe : String = Linker.sanitize_ident(sname);
		if (set_seen.has(sname) || skip_slots.has(safe)) : continue;
		set_seen[sname] = true;
		var stype : String = slots[sname].get("type", "*");
		var coerced : String = _primitive_coercion("val", stype);
		if (coerced != "val") :
			set_arms.append("\t\t\t%s: As3Object.profile_sets += 1; if (As3Object.profile_sites_enabled) : As3Object.profile_set_site(%s, %s); f_%s = %s; return" % [_quote_str(sname), _quote_str(qname), _quote_str(sname), safe, coerced]);
		elif (is_static || _is_leaf_type_name(stype)) :
			set_arms.append("\t\t\t%s: As3Object.profile_sets += 1; if (As3Object.profile_sites_enabled) : As3Object.profile_set_site(%s, %s); f_%s = val; return" % [_quote_str(sname), _quote_str(qname), _quote_str(sname), safe]);
		else :
			set_arms.append("\t\t\t%s: As3Object.profile_sets += 1; if (As3Object.profile_sites_enabled) : As3Object.profile_set_site(%s, %s); _gc_write(val); f_%s = val; return" % [_quote_str(sname), _quote_str(qname), _quote_str(sname), safe]);
	if (is_static || !set_arms.is_empty()) :
		lines.append("\tfunc _as3_set(key : Variant, val : Variant) -> void :");
		if (is_static) :
			lines.append("\t\t_ensure_cinit()");
		if (!set_arms.is_empty()) :
			lines.append("\t\tmatch key :");
			lines.append_array(set_arms);
		lines.append("\t\tsuper._as3_set(key, val)");

	# 3. _as3_call
	var call_arms := PackedStringArray();
	var call_seen : Dictionary = {};
	for mname : String in methods :
		if (call_seen.has(mname)) : continue;
		call_seen[mname] = true;
		var mid : int = methods[mname];
		var pcount : int = abc.methods[mid].parameters.size() if mid < abc.methods.size() else 0;
		var mret : String = abc.qualified_name(abc.methods[mid].return_type) if mid < abc.methods.size() else "";
		var safe : String = Linker.sanitize_ident(mname);
		var prefix : String = "\t\t\t%s: As3Object.profile_calls += 1; " % _quote_str(mname);
		if (mret.is_empty() || mret == "void") :
			# Void target: dispatch dynamically, because GDScript rejects taking the
			# value of a call that is statically known to return void.
			call_arms.append(prefix + "callv(&\"m_%s\", args.slice(0, %d) if args.size() > %d else args); return As3Rt.UNDEFINED" % [safe, pcount, pcount]);
		elif (pcount == 0) :
			call_arms.append(prefix + "return m_%s()" % safe);
		elif (pcount == 1) :
			call_arms.append(prefix + "return m_%s(args[0]) if !args.is_empty() else m_%s()" % [safe, safe]);
		elif (pcount == 2) :
			call_arms.append(prefix + "return m_%s(args[0], args[1]) if args.size() >= 2 else (m_%s(args[0]) if args.size() == 1 else m_%s())" % [safe, safe, safe]);
		else :
			call_arms.append(prefix + "return callv(&\"m_%s\", args.slice(0, %d) if args.size() > %d else args)" % [safe, pcount, pcount]);
	if (is_static) :
		var short_name : String = qname.get_slice(".", qname.get_slice_count(".") - 1);
		if (!short_name.is_empty() && !call_seen.has(short_name)) :
			call_arms.append("\t\t\t%s: As3Object.profile_calls += 1; return null if (args.is_empty() || args[0] == null || (args[0] is StringName && args[0] == As3Rt.UNDEFINED)) else args[0]" % _quote_str(short_name));
	if (is_static || !call_arms.is_empty()) :
		lines.append("\tfunc _as3_call(method_name : String, args : Array) -> Variant :");
		if (is_static) :
			lines.append("\t\t_ensure_cinit()");
		if (!call_arms.is_empty()) :
			lines.append("\t\tmatch method_name :");
			lines.append_array(call_arms);
		lines.append("\t\treturn super._as3_call(method_name, args)");

func _has_aot_ancestor(desc : Dictionary) -> bool :
	var sup : String = desc.super_qname;
	return _link.by_qname.has(sup) && !_link.by_qname[sup].is_stub;

func _is_leaf_value_class(desc : Dictionary) -> bool :
	var cur : Dictionary = desc;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		for sname : String in cur.inst_slots :
			var stype : String = cur.inst_slots[sname].get("type", "*");
			if (!(stype in ["int", "uint", "Number", "Boolean", "String"])) :
				return false;
		var sup : String = cur.super_qname;
		if (_link.by_qname.has(sup) && !_link.by_qname[sup].is_stub) :
			cur = _link.by_qname[sup];
		else :
			return sup in ["Object", "flash.geom.Point", "flash.geom.Rectangle",
				"flash.geom.Matrix", "flash.geom.ColorTransform", "flash.display.BitmapData"];
		guard += 1;
	return false;

func _inherits_event_dispatcher(desc : Dictionary) -> bool :
	var cur : String = desc.super_qname;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (cur in ["flash.events.EventDispatcher", "flash.display.DisplayObject", "flash.display.InteractiveObject",
				"flash.display.DisplayObjectContainer", "flash.display.Sprite", "flash.display.MovieClip",
				"flash.display.Bitmap", "flash.display.Loader", "flash.text.TextField", "flash.media.Sound",
				"flash.net.URLLoader", "flash.display.BitmapData"]) :
			return true;
		if (_link.by_qname.has(cur)) :
			cur = _link.by_qname[cur].super_qname;
		else :
			break;
		guard += 1;
	return false;

func _is_leaf_type_name(type_name : String) -> bool :
	if (type_name in ["int", "uint", "Number", "Boolean", "String",
			"flash.geom.Point", "flash.geom.Rectangle", "flash.geom.Matrix",
			"flash.geom.ColorTransform", "flash.display.BitmapData"]) :
		return true;
	if (_link != null && _link.has("by_qname") && _link.by_qname.has(type_name) && !_link.by_qname[type_name].is_stub) :
		return _is_leaf_value_class(_link.by_qname[type_name]);
	return false;

func _append_slot_decl(abc : Abc, safe : String, sinfo : Dictionary, lines : PackedStringArray, _is_static : bool = false) -> void :
	var stype : String = sinfo.get("type", "*");
	var def_lit : String = _default_literal(abc, sinfo);
	match stype :
		"int", "uint":
			var ilit : String = def_lit if (def_lit.is_valid_int()) else "0";
			lines.append("\tvar f_%s : int = %s" % [safe, ilit]);
		"Number":
			var flit : String = def_lit if (def_lit == "NAN" || def_lit == "INF" || def_lit == "-INF" || def_lit.is_valid_float() || def_lit.is_valid_int()) else "NAN";
			lines.append("\tvar f_%s : float = %s" % [safe, flit]);
		"Boolean":
			var blit : String = def_lit if (def_lit == "true" || def_lit == "false") else "false";
			lines.append("\tvar f_%s : bool = %s" % [safe, blit]);
		_:
			lines.append("\tvar f_%s : Variant = %s" % [safe, def_lit]);

static func _primitive_coercion(value : String, type_name : String) -> String :
	match type_name :
		"int": return "As3Rt.i32(%s)" % value;
		"uint": return "As3Rt.u32(%s)" % value;
		"Number": return "As3Rt.num(%s)" % value;
		"Boolean": return "As3Rt.truthy(%s)" % value;
		"String": return "As3Rt.coerce_s(%s)" % value;
		_: return value;

func _collect_inherited_slots(desc : Dictionary) -> Dictionary :
	var out : Dictionary = {};
	var cur : String = desc.super_qname;
	var guard : int = 0;
	while _link.by_qname.has(cur) && guard < 16 :
		var parent : Dictionary = _link.by_qname[cur];
		for sname : String in parent.inst_slots :
			out[Linker.sanitize_ident(sname)] = true;
		cur = parent.super_qname;
		guard += 1;
	# Guard built-in kernel fields ONLY for classes that actually inherit from that kernel base.
	# Each family lists the fields its kernel class really declares, so a movie class
	# that defines a same-named slot still gets its own field.
	if (cur in ["flash.display.DisplayObject", "flash.display.InteractiveObject",
			"flash.display.DisplayObjectContainer", "flash.display.Sprite", "flash.display.MovieClip"]) :
		for builtin_f : String in ["x", "y", "visible", "alpha", "name", "buttonMode", "useHandCursor"] :
			out[builtin_f] = true;
	elif (cur == "flash.display.Bitmap") :
		for builtin_f : String in ["x", "y", "visible", "alpha", "name", "bitmapData",
				"pixelSnapping", "smoothing", "buttonMode", "useHandCursor"] :
			out[builtin_f] = true;
	elif (cur == "flash.display.Loader") :
		for builtin_f : String in ["x", "y", "visible", "alpha", "name", "buttonMode", "useHandCursor"] :
			out[builtin_f] = true;
	elif (cur == "flash.text.TextField") :
		for builtin_f : String in ["x", "y", "visible", "alpha", "name", "width", "height",
				"text", "textColor", "autoSize", "type", "buttonMode", "useHandCursor"] :
			out[builtin_f] = true;
	elif (cur == "flash.geom.Point") :
		out["x"] = true; out["y"] = true;
	elif (cur == "flash.geom.Rectangle") :
		out["x"] = true; out["y"] = true; out["width"] = true; out["height"] = true;
	elif (cur == "flash.geom.Matrix") :
		for bf : String in ["a", "b", "c", "d", "tx", "ty"] : out[bf] = true;
	elif (cur == "flash.geom.ColorTransform") :
		for bf : String in ["redMultiplier", "greenMultiplier", "blueMultiplier", "alphaMultiplier",
				"redOffset", "greenOffset", "blueOffset", "alphaOffset"] : out[bf] = true;
	elif (cur == "flash.net.URLLoader") :
		out["data"] = true; out["dataFormat"] = true;
	elif (cur == "flash.net.URLRequest") :
		out["url"] = true;
	elif (cur == "flash.utils.ByteArray") :
		out["position"] = true;
	return out;

func _default_literal(abc : Abc, sinfo : Dictionary) -> String :
	var d_idx : int = sinfo.get("default_index", 0);
	var d_kind : int = sinfo.get("default_kind", 0);
	if (d_idx != 0) :
		return _abc_const_literal(abc, d_idx, d_kind);
	match sinfo.get("type", "*") :
		"int", "uint": return "0";
		"Number": return "NAN";
		"Boolean": return "false";
		"String": return "null";
		_: return "null";

func _abc_const_literal(abc : Abc, index : int, kind : int) -> String :
	match kind :
		0x01: return _quote_str(abc.strings[index]) if index < abc.strings.size() else "\"\"";
		0x03: return str(abc.integers[index]) if index < abc.integers.size() else "0";
		0x04: return str(abc.unsigned_integers[index]) if index < abc.unsigned_integers.size() else "0";
		0x06:
			var dv : float = abc.doubles[index] if index < abc.doubles.size() else NAN;
			return _float_lit(dv);
		0x0a: return "false";
		0x0b: return "true";
		0x0c: return "null";
		_: return "As3Rt.UNDEFINED";

## GDScript rejects a `-> Variant` override of a typed parent method ("signature
## doesn't match the parent"), so a method that overrides a kernel class must
## repeat the kernel's exact GDScript return type (even across intermediate AOT
## subclasses).
func _return_annotation(desc : Dictionary, fn_name : String, is_static : bool) -> String :
	if (is_static || _link == null || !_link.has("by_qname") || desc.is_empty()) :
		return "Variant";
	var cur : Dictionary = desc;
	var by_qn : Dictionary = _link.by_qname;
	var guard : int = 0;
	while guard < 16 :
		var sup : String = cur.get("super_qname", "Object");
		if (by_qn.has(sup)) :
			cur = by_qn[sup];
			guard += 1;
			continue;
		var base_gd : String = Linker.BUILTIN_BASE_MAP.get(sup, "");
		if (!base_gd.contains(".")) :
			return "Variant";
		return _kernel_method_return(base_gd, fn_name);
	return "Variant";

## Looks up the exact GDScript return annotation of `fn_name` on `base_gd` (or its
## kernel ancestors) using get_script_method_list().
func _kernel_method_return(base_gd : String, fn_name : String) -> String :
	var parts : PackedStringArray = base_gd.split(".");
	var module : String = parts[0];
	var cls_name : String = parts[1] if parts.size() > 1 else "";
	if (!_kernel_method_cache.has(base_gd)) :
		var table : Dictionary = {};
		var file_name : String = "As3MediaAndData" if module == "As3Data" else module;
		var outer : Variant = load("res://addons/swf_player/swf_runtime/kernel/%s.gd" % file_name);
		if (outer != null) :
			var target_script : Variant = outer.get_script_constant_map().get(cls_name);
			var cur_script : Variant = target_script;
			while cur_script is GDScript :
				for m : Dictionary in (cur_script as GDScript).get_script_method_list() :
					var mname : String = String(m.name);
					if (!table.has(mname)) :
						table[mname] = _gd_ret_to_annotation(m.get("return", {}));
				cur_script = (cur_script as GDScript).get_base_script();
		_kernel_method_cache[base_gd] = table;
	return _kernel_method_cache[base_gd].get(fn_name, "Variant");

static func _gd_ret_to_annotation(ret : Dictionary) -> String :
	var t : int = int(ret.get("type", TYPE_NIL));
	var usage : int = int(ret.get("usage", 0));
	match t :
		TYPE_NIL:
			return "Variant" if (usage & PROPERTY_USAGE_NIL_IS_VARIANT) != 0 else "void";
		TYPE_BOOL: return "bool";
		TYPE_INT: return "int";
		TYPE_FLOAT: return "float";
		TYPE_STRING: return "String";
		TYPE_ARRAY: return "Array";
		_: return "";

func _emit_method(abc : Abc, method_idx : int, fn_name : String, is_ctor : bool, is_static : bool,		desc : Dictionary, lines : PackedStringArray, ind : String, closures : Dictionary = {}) -> void :
	var minfo : Dictionary = abc.methods[method_idx] if method_idx < abc.methods.size() else {};
	var ret_t : String = abc.qualified_name(minfo.return_type) if !minfo.is_empty() else "";
	var annotation : String = "void" if is_ctor else _return_annotation(desc, fn_name, is_static);
	var is_void_ret : bool = (annotation == "void");
	var def_ret : String = "" if is_void_ret else _default_ret_expr(ret_t);
	if (!abc.bodies.has(method_idx)) :
		lines.append("%sfunc %s() -> %s : return%s" % [ind, fn_name, annotation if !annotation.is_empty() else "Variant", "" if is_void_ret else " " + def_ret]);
		return;
	var body : Dictionary = abc.bodies[method_idx];
	var ir : Dictionary = Ir.decode_body(body);
	if (ir.error != OK) :
		_errors.append("IR decode error in %s.%s (method %d): %s" % [desc.qname, fn_name, method_idx, ir.get("detail", "")]);
		lines.append("%sfunc %s() -> Variant : return %s" % [ind, fn_name, def_ret]);
		return;

	var param_count : int = minfo.parameters.size();
	var optional : Array = minfo.get("optional", []);
	var first_opt : int = param_count - optional.size();

	# Function signature
	if (is_ctor) :
		lines.append("%sfunc _as3_init(_args : Array = []) -> void :" % ind);
	else :
		var params := PackedStringArray();
		for p : int in range(param_count) :
			var def_val : String = "As3Rt.UNDEFINED";
			if (p >= first_opt) :
				var opt_entry : Dictionary = optional[p - first_opt];
				def_val = _abc_const_literal(abc, opt_entry.index, opt_entry.kind);
			params.append("_p%d : Variant = %s" % [p, def_val]);
		if (annotation.is_empty()) :
			lines.append("%sfunc %s(%s) :" % [ind, fn_name, ", ".join(params)]);
		else :
			lines.append("%sfunc %s(%s) -> %s :" % [ind, fn_name, ", ".join(params), annotation]);

	var bi : String = ind + "\t";
	var num_locals : int = maxi(body.locals, param_count + 1);

	# Declare local registers (compact form: GDScript untyped var == Variant)
	lines.append("%svar _l0 = self" % bi);
	for li : int in range(1, num_locals) :
		var initial : String = "As3Rt.UNDEFINED";
		if (li <= param_count) :
			var index : int = li - 1;
			if (is_ctor) :
				if (index >= first_opt) :
					var opt_entry : Dictionary = optional[index - first_opt];
					initial = _abc_const_literal(abc, opt_entry.index, opt_entry.kind);
				initial = "_args[%d] if _args.size() > %d else %s" % [index, index, initial];
			else :
				initial = "_p%d" % index;
			initial = _primitive_coercion(initial, abc.qualified_name(minfo.parameters[index]));
		lines.append("%svar _l%d = %s" % [bi, li, initial]);

	var uses_scope : bool = _body_uses_scope(ir.ops);

	# Compute entry stack depth for each basic block via BFS
	var blocks : Array = ir.blocks;
	if (blocks.is_empty()) :
		lines.append("%sreturn%s" % [bi, "" if is_ctor else " " + def_ret]);
		return;
	_compute_block_stack_depths(abc, ir.ops, blocks);
	var local_types : Array[String] = _infer_local_types(abc, minfo, ir.ops, desc, is_static, num_locals);
	if (blocks.size() > 1) :
		_compute_block_stack_types(abc, ir.ops, blocks, local_types);

	var ctx : Dictionary = {
		"abc": abc,
		"desc": desc,
		"is_ctor": is_ctor,
		"is_static": is_static,
		"return_type": ret_t,
		"is_void_ret": is_void_ret,
		"def_ret": def_ret,
		"uses_scope": uses_scope,
		"closures": closures,
		"has_exc": !ir.exceptions.is_empty(),
		"local_types": local_types,
		"block_count": blocks.size(),
		"max_sp": 0,
	};

	var body_lines := PackedStringArray();
	if (blocks.size() == 1) :
		# Straight-line fast path: zero loop/dispatch overhead!
		_emit_block(blocks[0], ir.ops, ctx, body_lines, bi, true);
		var last_op : int = ir.ops[blocks[0].end - 1].op if blocks[0].end > blocks[0].start else 0;
		if (last_op != 0x47 && last_op != 0x48 && last_op != 0x03) :
			body_lines.append("%sreturn%s" % [bi, "" if is_ctor else " " + def_ret]);
	else :
		body_lines.append("%svar _pc : int = 0" % bi);
		body_lines.append("%swhile true:" % bi);
		_emit_binary_dispatch(blocks, 0, blocks.size(), ir.ops, ctx, body_lines, bi + "\t");
		if (!is_ctor) :
			body_lines.append("%sreturn %s" % [bi, def_ret]);

	# Emit only the exact stack registers actually referenced after expression folding
	var used_regs : Dictionary = _collect_used_stack_regs(body_lines);
	var reg_indices : Array = used_regs.keys();
	reg_indices.sort();
	for si : int in reg_indices :
		lines.append("%svar _s%d" % [bi, si]);
	if (uses_scope) :
		lines.append("%svar _sc : Array = []" % bi);
	for bl : String in body_lines :
		if (!bl.is_empty()) :
			lines.append(bl);

func _emit_binary_dispatch(blocks : Array, lo : int, hi : int, ops : Array, ctx : Dictionary,
		lines : PackedStringArray, ind : String) -> void :
	if (hi - lo == 1) :
		_emit_block(blocks[lo], ops, ctx, lines, ind, false);
		return;
	@warning_ignore("integer_division")
	var mid : int = (lo + hi) / 2;
	lines.append("%sif _pc < %d:" % [ind, mid]);
	_emit_binary_dispatch(blocks, lo, mid, ops, ctx, lines, ind + "\t");
	lines.append("%selse:" % ind);
	_emit_binary_dispatch(blocks, mid, hi, ops, ctx, lines, ind + "\t");

func _emit_block(block : Dictionary, ops : Array, ctx : Dictionary, lines : PackedStringArray,
		ind : String, single_block : bool) -> void :
	# Dead padding inserted by SWF obfuscators: keep the block as a dispatch stub
	# so `_pc` routing stays intact, but never translate its junk instructions.
	if (!block.get("reachable", true)) :
		if (int(block.id) + 1 < int(ctx.get("block_count", 0))) :
			lines.append("%s_pc = %d" % [ind, int(block.id) + 1]);
		else :
			lines.append("%sreturn%s" % [ind, "" if ctx.is_ctor else " " + ctx.def_ret]);
		return;
	var start_line : int = lines.size();
	var abc : Abc = ctx.abc;
	var sp : int = maxi(0, block.entry_sp);
	var terminated : bool = false;
	var ret_void : String = "return" if ctx.is_ctor else ("return " + ctx.def_ret);

	var self_slots : Dictionary = {};
	var dead_push_line : Dictionary = {}; # sp -> line index in `lines` if pure side-effect-free push (self/static)
	var stack_types : Dictionary = {};
	var entry_st : Variant = block.get("entry_stack_types");
	if (entry_st is Dictionary) :
		for sk : int in entry_st :
			var t : String = entry_st[sk];
			if (!t.is_empty() && t != "*") :
				stack_types[sk] = t;
	var cur_local_types : Array[String] = ctx.local_types.duplicate();
	var self_type : String = "" if (ctx.desc.get("qname", "").is_empty() || ctx.desc.get("qname", "") == "<script>") else (("static:" + ctx.desc.qname) if ctx.is_static else ctx.desc.qname);
	var const_statics : Dictionary = _link.get("const_statics", {});
	for i : int in range(block.start, block.end) :
		var inst : Dictionary = ops[i];
		var op : int = inst.op;
		var prev_sp : int = sp;
		var pushed_self_at : int = -1;
		var pushed_type_at : int = -1;
		var pushed_type : String = "";
		match op :
			0x02, 0x09: # nop / neutralized dead branch
				pass;
			0x20: # pushnull
				lines.append("%s_s%d = null" % [ind, sp]);
				pushed_type_at = sp; pushed_type = "null";
				sp += 1;
			0x21: # pushundefined
				lines.append("%s_s%d = As3Rt.UNDEFINED" % [ind, sp]); sp += 1;
			0x24: # pushbyte
				var bv : int = inst.a - 256 if inst.a >= 128 else inst.a;
				lines.append("%s_s%d = %d" % [ind, sp, bv]);
				pushed_type_at = sp; pushed_type = "int";
				sp += 1;
			0x25: # pushshort
				lines.append("%s_s%d = %d" % [ind, sp, inst.a]);
				pushed_type_at = sp; pushed_type = "int";
				sp += 1;
			0x26, 0x27: # pushtrue / pushfalse
				lines.append("%s_s%d = %s" % [ind, sp, "true" if op == 0x26 else "false"]);
				pushed_type_at = sp; pushed_type = "Boolean";
				sp += 1;
			0x28: # pushnan
				lines.append("%s_s%d = NAN" % [ind, sp]);
				pushed_type_at = sp; pushed_type = "Number";
				sp += 1;
			0x29: # pop
				sp = maxi(0, sp - 1);
			0x2a: # dup
				if (sp > 0) :
					if (self_slots.has(sp - 1)) : pushed_self_at = sp;
					dead_push_line.erase(sp - 1);
					if (stack_types.has(sp - 1)) :
						pushed_type_at = sp; pushed_type = stack_types[sp - 1];
					lines.append("%s_s%d = _s%d" % [ind, sp, sp - 1]); sp += 1;
			0x2b: # swap
				if (sp >= 2) :
					dead_push_line.erase(sp - 1);
					dead_push_line.erase(sp - 2);
					var a_s : bool = self_slots.has(sp - 1);
					var b_s : bool = self_slots.has(sp - 2);
					if (a_s) :
						self_slots[sp - 2] = true;
					else :
						self_slots.erase(sp - 2);
					if (b_s) :
						self_slots[sp - 1] = true;
					else :
						self_slots.erase(sp - 1);
					var a_t : String = stack_types.get(sp - 1, "");
					var b_t : String = stack_types.get(sp - 2, "");
					if (!a_t.is_empty()) : stack_types[sp - 2] = a_t;
					else : stack_types.erase(sp - 2);
					if (!b_t.is_empty()) : stack_types[sp - 1] = b_t;
					else : stack_types.erase(sp - 1);
					lines.append("%svar _sw%d : Variant = _s%d; _s%d = _s%d; _s%d = _sw%d" % [ind, i, sp - 1, sp - 1, sp - 2, sp - 2, i]);
			0x2c: # pushstring
				var sv : String = abc.strings[inst.a] if inst.a < abc.strings.size() else "";
				lines.append("%s_s%d = %s" % [ind, sp, _quote_str(sv)]);
				pushed_type_at = sp; pushed_type = "String";
				sp += 1;
			0x2d: # pushint
				var iv : int = abc.integers[inst.a] if inst.a < abc.integers.size() else 0;
				lines.append("%s_s%d = %d" % [ind, sp, iv]);
				pushed_type_at = sp; pushed_type = "int";
				sp += 1;
			0x2e: # pushuint
				var uv : int = abc.unsigned_integers[inst.a] if inst.a < abc.unsigned_integers.size() else 0;
				lines.append("%s_s%d = %d" % [ind, sp, uv]);
				pushed_type_at = sp; pushed_type = "uint";
				sp += 1;
			0x2f: # pushdouble
				var dv : float = abc.doubles[inst.a] if inst.a < abc.doubles.size() else NAN;
				lines.append("%s_s%d = %s" % [ind, sp, _float_lit(dv)]);
				pushed_type_at = sp; pushed_type = "Number";
				sp += 1;
			0x30: # pushscope
				sp = maxi(0, sp - 1);
				if (ctx.uses_scope) :
					lines.append("%s_sc.append(_s%d)" % [ind, sp]);
			0x1d: # popscope
				if (ctx.uses_scope) :
					lines.append("%sif !_sc.is_empty(): _sc.pop_back()" % ind);
			0x64: # getglobalscope
				lines.append("%s_s%d = _dom" % [ind, sp]); sp += 1;
			0x65: # getscopeobject
				lines.append("%s_s%d = _sc[%d] if %d < _sc.size() else self" % [ind, sp, inst.a, inst.a]); sp += 1;
			0x62, 0xd0, 0xd1, 0xd2, 0xd3: # getlocal*
				var li : int = inst.a if op == 0x62 else op - 0xd0;
				if (li == 0 && !self_type.is_empty()) : pushed_self_at = sp;
				if (li < cur_local_types.size() && !cur_local_types[li].is_empty()) :
					pushed_type_at = sp; pushed_type = cur_local_types[li];
				# Skip dead getlocal_0 immediately consumed by unused pushscope
				if (!(li == 0 && !ctx.uses_scope && i + 1 < block.end && ops[i + 1].op == 0x30)) :
					if (li == 0 && !self_type.is_empty()) :
						dead_push_line[sp] = lines.size();
					lines.append("%s_s%d = _l%d" % [ind, sp, li]);
				sp += 1;
			0x63, 0xd4, 0xd5, 0xd6, 0xd7: # setlocal*
				var li : int = inst.a if op == 0x63 else op - 0xd4;
				sp = maxi(0, sp - 1);
				if (li < cur_local_types.size()) :
					var vt : String = stack_types.get(sp, "");
					cur_local_types[li] = "" if (vt == "null" || vt == "*" || vt == "Object") else vt;
				lines.append("%s_l%d = _s%d" % [ind, li, sp]);
			0x08: # kill
				if (inst.a < cur_local_types.size()) :
					cur_local_types[inst.a] = "";
				lines.append("%s_l%d = As3Rt.UNDEFINED" % [ind, inst.a]);
			0x92: # inclocal
				if (inst.a < cur_local_types.size() && _is_num_type(cur_local_types[inst.a])) :
					lines.append("%s_l%d = _l%d + 1.0" % [ind, inst.a, inst.a]);
				else :
					lines.append("%s_l%d = As3Rt.num(_l%d) + 1.0" % [ind, inst.a, inst.a]);
				if (inst.a < cur_local_types.size()) : cur_local_types[inst.a] = "Number";
			0x94: # declocal
				if (inst.a < cur_local_types.size() && _is_num_type(cur_local_types[inst.a])) :
					lines.append("%s_l%d = _l%d - 1.0" % [ind, inst.a, inst.a]);
				else :
					lines.append("%s_l%d = As3Rt.num(_l%d) - 1.0" % [ind, inst.a, inst.a]);
				if (inst.a < cur_local_types.size()) : cur_local_types[inst.a] = "Number";
			0xc2: # inclocal_i
				if (inst.a < cur_local_types.size() && cur_local_types[inst.a] == "int") :
					lines.append("%s_l%d = _l%d + 1" % [ind, inst.a, inst.a]);
				else :
					lines.append("%s_l%d = As3Rt.i32_int(As3Rt.i32(_l%d) + 1)" % [ind, inst.a, inst.a]);
				if (inst.a < cur_local_types.size()) : cur_local_types[inst.a] = "int";
			0xc3: # declocal_i
				if (inst.a < cur_local_types.size() && cur_local_types[inst.a] == "int") :
					lines.append("%s_l%d = _l%d - 1" % [ind, inst.a, inst.a]);
				else :
					lines.append("%s_l%d = As3Rt.i32_int(As3Rt.i32(_l%d) - 1)" % [ind, inst.a, inst.a]);
				if (inst.a < cur_local_types.size()) : cur_local_types[inst.a] = "int";
			0x70: # convert_s
				var t : int = maxi(0, sp - 1);
				if (stack_types.get(t, "") != "String") :
					lines.append("%s_s%d = As3Rt.to_str(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "String";
			0x85: # coerce_s
				var t : int = maxi(0, sp - 1);
				if (stack_types.get(t, "") != "String") :
					lines.append("%s_s%d = As3Rt.coerce_s(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "String";
			0x73, 0x83: # convert_i / coerce_i
				var t : int = maxi(0, sp - 1);
				if (stack_types.get(t, "") != "int") :
					lines.append("%s_s%d = As3Rt.i32(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "int";
			0x74, 0x88: # convert_u / coerce_u
				var t : int = maxi(0, sp - 1);
				if (stack_types.get(t, "") != "uint") :
					lines.append("%s_s%d = As3Rt.u32(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "uint";
			0x75, 0x84: # convert_d / coerce_d
				var t : int = maxi(0, sp - 1);
				var st_t : String = stack_types.get(t, "");
				if (st_t == "int" || st_t == "uint") :
					lines.append("%s_s%d = float(_s%d)" % [ind, t, t]);
				elif (st_t != "Number") :
					lines.append("%s_s%d = As3Rt.num(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "Number";
			0x76, 0x81: # convert_b / coerce_b
				var t : int = maxi(0, sp - 1);
				if (stack_types.get(t, "") != "Boolean") :
					lines.append("%s_s%d = As3Rt.truthy(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "Boolean";
			0x80: # coerce
				var t : int = maxi(0, sp - 1);
				var tname : String = abc.qualified_name(inst.a);
				var value : String = "_s%d" % t;
				if (stack_types.get(t, "") != tname) :
					var coerced : String = _primitive_coercion(value, tname);
					if (value != coerced) :
						lines.append("%s%s = %s" % [ind, value, coerced]);
				pushed_type_at = t; pushed_type = tname;
			0x82: # coerce_a
				var t : int = maxi(0, sp - 1);
				if (stack_types.has(t)) :
					pushed_type_at = t; pushed_type = stack_types[t];
			0x86: # astype
				var t : int = maxi(0, sp - 1); var tname : String = abc.qualified_name(inst.a);
				lines.append("%s_s%d = As3Rt.as_type(_s%d, %s)" % [ind, t, t, _quote_str(tname)]);
				pushed_type_at = t; pushed_type = tname;
			0x87: # astypelate
				sp = maxi(1, sp) - 1;
				lines.append("%s_s%d = As3Rt.as_type(_s%d, _s%d._as3_class_name() if _s%d is As3Object else As3Rt.to_str(_s%d))" % [ind, sp - 1, sp - 1, sp, sp, sp]);
			0xb2: # istype
				var t : int = maxi(0, sp - 1); var tname : String = abc.qualified_name(inst.a);
				lines.append("%s_s%d = As3Rt.is_type(_s%d, %s)" % [ind, t, t, _quote_str(tname)]);
				pushed_type_at = t; pushed_type = "Boolean";
			0xb3: # istypelate
				sp = maxi(1, sp) - 1;
				lines.append("%s_s%d = As3Rt.is_type(_s%d, _s%d._as3_class_name() if _s%d is As3Object else As3Rt.to_str(_s%d))" % [ind, sp - 1, sp - 1, sp, sp, sp]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0x6c: # getslot
				var t : int = maxi(0, sp - 1);
				lines.append("%s_s%d = As3Rt.getp(_s%d, \"_slot_%d\")" % [ind, t, t, inst.a]);
			0x6d: # setslot
				sp = maxi(0, sp - 2);
				lines.append("%sAs3Rt.setp(_s%d, \"_slot_%d\", _s%d)" % [ind, sp, inst.a, sp + 1]);
			0x5a: # newcatch
				lines.append("%s_s%d = As3Object.new()" % [ind, sp]); sp += 1;
			0xb4: # in
				sp = maxi(1, sp) - 1;
				lines.append("%s_s%d = As3Rt.has_in(_s%d, _s%d)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0x95: # typeof
				var t : int = maxi(0, sp - 1); lines.append("%s_s%d = \"object\"" % [ind, t]);
				pushed_type_at = t; pushed_type = "String";
			0x90: # negate
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = -_s%d" % [ind, t, t] if _is_num_type(t0) else "%s_s%d = -As3Rt.num(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "Number";
			0x91: # increment
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = _s%d + 1.0" % [ind, t, t] if _is_num_type(t0) else "%s_s%d = As3Rt.num(_s%d) + 1.0" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "Number";
			0x93: # decrement
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = _s%d - 1.0" % [ind, t, t] if _is_num_type(t0) else "%s_s%d = As3Rt.num(_s%d) - 1.0" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "Number";
			0x96: # not
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = !_s%d" % [ind, t, t] if t0 == "Boolean" else "%s_s%d = !As3Rt.truthy(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "Boolean";
			0x97: # bitnot
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = ~_s%d" % [ind, t, t] if t0 == "int" else "%s_s%d = ~As3Rt.i32(_s%d)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "int";
			0xc0: # increment_i
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = _s%d + 1" % [ind, t, t] if t0 == "int" else "%s_s%d = As3Rt.i32_int(As3Rt.i32(_s%d) + 1)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "int";
			0xc1: # decrement_i
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = _s%d - 1" % [ind, t, t] if t0 == "int" else "%s_s%d = As3Rt.i32_int(As3Rt.i32(_s%d) - 1)" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "int";
			0xc4: # negate_i
				var t : int = maxi(0, sp - 1);
				var t0 : String = stack_types.get(t, "");
				lines.append("%s_s%d = -_s%d" % [ind, t, t] if t0 == "int" else "%s_s%d = As3Rt.i32_int(-As3Rt.i32(_s%d))" % [ind, t, t]);
				pushed_type_at = t; pushed_type = "int";
			0xa0: # add
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				if (_is_num_type(tl) && _is_num_type(tr)) :
					lines.append("%s_s%d = _s%d + _s%d" % [ind, sp - 1, sp - 1, sp]);
					pushed_type_at = sp - 1; pushed_type = "int" if (tl == "int" && tr == "int") else "Number";
				else :
					lines.append("%s_s%d = As3Rt.add(_s%d, _s%d)" % [ind, sp - 1, sp - 1, sp]);
					if (tl == "String" || tr == "String") :
						pushed_type_at = sp - 1; pushed_type = "String";
			0xa1: # subtract
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "_s%d" % (sp - 1) if _is_num_type(tl) else "As3Rt.num(_s%d)" % (sp - 1);
				var er : String = "_s%d" % sp if _is_num_type(tr) else "As3Rt.num(_s%d)" % sp;
				lines.append("%s_s%d = %s - %s" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "Number";
			0xa2: # multiply
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "_s%d" % (sp - 1) if _is_num_type(tl) else "As3Rt.num(_s%d)" % (sp - 1);
				var er : String = "_s%d" % sp if _is_num_type(tr) else "As3Rt.num(_s%d)" % sp;
				lines.append("%s_s%d = %s * %s" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "Number";
			0xa3: # divide
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "float(_s%d)" % (sp - 1) if _is_num_type(tl) else "As3Rt.num(_s%d)" % (sp - 1);
				var er : String = "float(_s%d)" % sp if _is_num_type(tr) else "As3Rt.num(_s%d)" % sp;
				lines.append("%s_s%d = %s / %s" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "Number";
			0xa4: # modulo
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "float(_s%d)" % (sp - 1) if _is_num_type(tl) else "As3Rt.num(_s%d)" % (sp - 1);
				var er : String = "float(_s%d)" % sp if _is_num_type(tr) else "As3Rt.num(_s%d)" % sp;
				lines.append("%s_s%d = As3Rt.mod(%s, %s)" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "Number";
			0xa5: # lshift
				sp = maxi(1, sp) - 1;
				lines.append("%s_s%d = As3Rt.i32_int(As3Rt.i32(_s%d) << (As3Rt.i32(_s%d) & 31))" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xa6: # rshift
				sp = maxi(1, sp) - 1;
				lines.append("%s_s%d = As3Rt.i32(_s%d) >> (As3Rt.i32(_s%d) & 31)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xa7: # urshift
				sp = maxi(1, sp) - 1;
				lines.append("%s_s%d = (As3Rt.i32(_s%d) & 0xffffffff) >> (As3Rt.i32(_s%d) & 31)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "uint";
			0xa8: # bitand
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "_s%d" % (sp - 1) if tl == "int" else "As3Rt.i32(_s%d)" % (sp - 1);
				var er : String = "_s%d" % sp if tr == "int" else "As3Rt.i32(_s%d)" % sp;
				lines.append("%s_s%d = %s & %s" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xa9: # bitor
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "_s%d" % (sp - 1) if tl == "int" else "As3Rt.i32(_s%d)" % (sp - 1);
				var er : String = "_s%d" % sp if tr == "int" else "As3Rt.i32(_s%d)" % sp;
				lines.append("%s_s%d = %s | %s" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xaa: # bitxor
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				var el : String = "_s%d" % (sp - 1) if tl == "int" else "As3Rt.i32(_s%d)" % (sp - 1);
				var er : String = "_s%d" % sp if tr == "int" else "As3Rt.i32(_s%d)" % sp;
				lines.append("%s_s%d = %s ^ %s" % [ind, sp - 1, el, er]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xc5: # add_i
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				if (tl == "int" && tr == "int") :
					lines.append("%s_s%d = _s%d + _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.i32_int(As3Rt.i32(_s%d) + As3Rt.i32(_s%d))" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xc6: # subtract_i
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				if (tl == "int" && tr == "int") :
					lines.append("%s_s%d = _s%d - _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.i32_int(As3Rt.i32(_s%d) - As3Rt.i32(_s%d))" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xc7: # multiply_i
				sp = maxi(1, sp) - 1;
				var tl : String = stack_types.get(sp - 1, "");
				var tr : String = stack_types.get(sp, "");
				if (tl == "int" && tr == "int") :
					lines.append("%s_s%d = _s%d * _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.i32_int(As3Rt.i32(_s%d) * As3Rt.i32(_s%d))" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "int";
			0xab: # equals
				sp = maxi(1, sp) - 1; lines.append("%s_s%d = As3Rt.eq(_s%d, _s%d, false)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0xac: # strictequals
				sp = maxi(1, sp) - 1; lines.append("%s_s%d = As3Rt.eq(_s%d, _s%d, true)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0xad: # lessthan
				sp = maxi(1, sp) - 1;
				if (_is_num_type(stack_types.get(sp - 1, "")) && _is_num_type(stack_types.get(sp, ""))) :
					lines.append("%s_s%d = _s%d < _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.lt(_s%d, _s%d)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0xae: # lessequals
				sp = maxi(1, sp) - 1;
				if (_is_num_type(stack_types.get(sp - 1, "")) && _is_num_type(stack_types.get(sp, ""))) :
					lines.append("%s_s%d = _s%d <= _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.le(_s%d, _s%d)" % [ind, sp - 1, sp - 1, sp]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0xaf: # greaterthan
				sp = maxi(1, sp) - 1;
				if (_is_num_type(stack_types.get(sp - 1, "")) && _is_num_type(stack_types.get(sp, ""))) :
					lines.append("%s_s%d = _s%d > _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.lt(_s%d, _s%d)" % [ind, sp - 1, sp, sp - 1]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0xb0: # greaterequals
				sp = maxi(1, sp) - 1;
				if (_is_num_type(stack_types.get(sp - 1, "")) && _is_num_type(stack_types.get(sp, ""))) :
					lines.append("%s_s%d = _s%d >= _s%d" % [ind, sp - 1, sp - 1, sp]);
				else :
					lines.append("%s_s%d = As3Rt.le(_s%d, _s%d)" % [ind, sp - 1, sp, sp - 1]);
				pushed_type_at = sp - 1; pushed_type = "Boolean";
			0x56: # newarray
				var cnt : int = inst.a;
				sp = maxi(0, sp - cnt);
				var items := PackedStringArray();
				for k : int in range(cnt) : items.append("_s%d" % (sp + k));
				lines.append("%s_s%d = As3Data.As3Array.new([%s])" % [ind, sp, ", ".join(items)]);
				pushed_type_at = sp; pushed_type = "Array";
				sp += 1;
			0x55: # newobject
				var cnt : int = inst.a;
				sp = maxi(0, sp - cnt * 2);
				lines.append("%svar _no%d := As3Object.new()" % [ind, i]);
				for k : int in range(cnt) :
					lines.append("%s_no%d._as3_set(_s%d, _s%d)" % [ind, i, sp + k * 2, sp + k * 2 + 1]);
				lines.append("%s_s%d = _no%d" % [ind, sp, i]);
				sp += 1;
			0x57: # newactivation
				lines.append("%s_s%d = As3Object.new()" % [ind, sp]); sp += 1;
			0x40: # newfunction
				ctx.closures[inst.a] = true;
				var binder : String = "Callable" if ctx.desc.qname == "<script>" else "As3Rt.bind_method";
				lines.append("%s_s%d = %s(self, &\"_fn_%d\")" % [ind, sp, binder, inst.a]); sp += 1;
			0x53: # applytype (e.g., Vector.<T>)
				var argc : int = inst.a;
				sp = maxi(0, sp - argc);
				# Keep base type ("__AS3__.vec.Vector") on stack
			0x5d, 0x5e: # findpropstrict / findproperty
				var qn : String = abc.qualified_name(inst.a);
				var ln : String = abc.local_name(inst.a);
				var static_owner : String = _find_static_owner(ctx.desc, ln);
				if (ln == "trace" || qn in ["flash.utils.getTimer", "flash.utils.getQualifiedClassName",
						"flash.utils.getDefinitionByName", "Math", "int", "uint", "Number", "Boolean", "String",
						"parseInt", "parseFloat", "isNaN", "isFinite"]) :
					lines.append("%s_s%d = %s" % [ind, sp, _quote_str(qn if !qn.is_empty() else ln)]);
				elif (_is_member_of_self(ctx.desc, ln, ctx.is_static)) :
					if (!self_type.is_empty()) :
						pushed_self_at = sp;
						pushed_type_at = sp; pushed_type = self_type;
						dead_push_line[sp] = lines.size();
					lines.append("%s_s%d = self" % [ind, sp]);
				elif (!static_owner.is_empty()) :
					pushed_type_at = sp; pushed_type = "static:" + static_owner;
					dead_push_line[sp] = lines.size();
					if (_shard_classes.has(static_owner)) :
						lines.append("%s_s%d = _mod._statics[%s]" % [ind, sp, _quote_str(static_owner)]);
					else :
						lines.append("%s_s%d = _dom.get_static(%s)" % [ind, sp, _quote_str(static_owner)]);
				elif (_link.by_qname.has(qn)) :
					if (!_link.by_qname[qn].is_stub) :
						pushed_type_at = sp; pushed_type = "static:" + qn;
					dead_push_line[sp] = lines.size();
					if (_shard_classes.has(qn)) :
						lines.append("%s_s%d = _mod._statics.get(%s, %s)" % [ind, sp, _quote_str(qn), _quote_str(qn)]);
					else :
						lines.append("%s_s%d = _dom.get_static_or_name(%s)" % [ind, sp, _quote_str(qn)]);
				else :
					dead_push_line[sp] = lines.size();
					lines.append("%s_s%d = _dom.get_definition(%s)" % [ind, sp, _quote_str(qn if !qn.is_empty() else ln)]);
				sp += 1;
			0x60: # getlex
				var qn : String = abc.qualified_name(inst.a);
				var ln : String = abc.local_name(inst.a);
				var static_owner : String = _find_static_owner(ctx.desc, ln);
				if (ln == "undefined" && qn == "undefined") :
					lines.append("%s_s%d = As3Rt.UNDEFINED" % [ind, sp]);
				elif (ln == "NaN" && qn == "NaN") :
					lines.append("%s_s%d = NAN" % [ind, sp]);
					pushed_type_at = sp; pushed_type = "Number";
				elif (ln == "Infinity" && qn == "Infinity") :
					lines.append("%s_s%d = INF" % [ind, sp]);
					pushed_type_at = sp; pushed_type = "Number";
				elif (_is_member_of_self(ctx.desc, ln, ctx.is_static)) :
					var sres : Dictionary = _resolve_get(self_type, ln, "self", true);
					if (!sres.is_empty()) :
						lines.append("%s_s%d = %s" % [ind, sp, sres.expr]);
						pushed_type_at = sp; pushed_type = sres.type;
					else :
						lines.append("%s_s%d = %s" % [ind, sp, _self_get_expr(ctx.desc, ln, ctx.is_static)]);
				elif (!static_owner.is_empty()) :
					var ck : String = static_owner + "." + ln;
					if (const_statics.has(ck)) :
						lines.append("%s_s%d = %s" % [ind, sp, const_statics[ck]]);
						pushed_type_at = sp; pushed_type = _lit_type(const_statics[ck]);
					else :
						var st_ref : String = ("_mod._statics[%s]" % _quote_str(static_owner)) if _shard_classes.has(static_owner) else ("_dom.get_static(%s)" % _quote_str(static_owner));
						var sres : Dictionary = _resolve_get("static:" + static_owner, ln, st_ref, false);
						if (!sres.is_empty()) :
							if (!sres.pre.is_empty()) : lines.append("%s%s" % [ind, sres.pre]);
							lines.append("%s_s%d = %s" % [ind, sp, sres.expr]);
							pushed_type_at = sp; pushed_type = sres.type;
						else :
							lines.append("%s_s%d = As3Rt.getp(%s, %s)" % [ind, sp, st_ref, _quote_str(ln)]);
				elif (_link.by_qname.has(qn)) :
					if (!_link.by_qname[qn].is_stub) :
						pushed_type_at = sp; pushed_type = "static:" + qn;
					dead_push_line[sp] = lines.size();
					if (_shard_classes.has(qn)) :
						lines.append("%s_s%d = _mod._statics.get(%s, %s)" % [ind, sp, _quote_str(qn), _quote_str(qn)]);
					else :
						lines.append("%s_s%d = _dom.get_static_or_name(%s)" % [ind, sp, _quote_str(qn)]);
				elif (qn == "Math" || qn.begins_with("flash.") || qn in ["Object", "Array", "RegExp", "XML", "XMLList", "Error", "Number", "int", "uint", "String", "Boolean", "__AS3__.vec.Vector"]) :
					dead_push_line[sp] = lines.size();
					lines.append("%s_s%d = %s" % [ind, sp, _quote_str(qn)]);
				else :
					lines.append("%s_s%d = _dom.get_definition(%s)" % [ind, sp, _quote_str(qn if !qn.is_empty() else ln)]);
				sp += 1;
			0x04, 0x66: # getsuper / getproperty
				# Inherited slots live on the same (flattened) instance in this object
				# model, so a super-property read is the same lookup as getproperty.
				var late : bool = _is_late_name(abc, inst.a);
				if (late) :
					sp = maxi(0, sp - 2);
					var rt : String = stack_types.get(sp, "");
					var it : String = stack_types.get(sp + 1, "");
					if (rt in ["Array", "__AS3__.vec.Vector"] && it in ["int", "uint"]) :
						lines.append("%s_s%d = _s%d.get_at(_s%d) if _s%d is As3Data.As3Array else As3Rt.getp(_s%d, _s%d)" % [ind, sp, sp, sp + 1, sp, sp, sp + 1]);
					else :
						lines.append("%s_s%d = As3Rt.getp(_s%d, _s%d)" % [ind, sp, sp, sp + 1]);
					sp += 1;
				else :
					var ln : String = abc.local_name(inst.a);
					var nkind : int = abc.names[inst.a].kind if inst.a > 0 && inst.a < abc.names.size() else 0;
					var key_name : String = "@" + ln if nkind in [13, 14, 16, 18, 28] else ln;
					var t : int = maxi(0, sp - 1);
					var folded : bool = false;
					if (i > block.start && ops[i - 1].op == 0x60) :
						var prev_qn : String = abc.qualified_name(ops[i - 1].a);
						var full_c : String = prev_qn + "." + ln;
						if (BUILTIN_CONSTS.has(full_c)) :
							if (dead_push_line.has(t)) : lines[dead_push_line[t]] = "";
							lines.append("%s_s%d = %s" % [ind, t, BUILTIN_CONSTS[full_c]]);
							pushed_type_at = t; pushed_type = _lit_type(BUILTIN_CONSTS[full_c]);
							folded = true;
						elif (const_statics.has(full_c)) :
							if (dead_push_line.has(t)) : lines[dead_push_line[t]] = "";
							lines.append("%s_s%d = %s" % [ind, t, const_statics[full_c]]);
							pushed_type_at = t; pushed_type = _lit_type(const_statics[full_c]);
							folded = true;
					if (!folded) :
						var is_s : bool = self_slots.has(t);
						var recv_t : String = self_type if is_s else stack_types.get(t, "");
						var gres : Dictionary = _resolve_get(recv_t, key_name, "_s%d" % t, is_s) if (!key_name.begins_with("@") && !recv_t.is_empty()) else {};
						if (!gres.is_empty()) :
							if (is_s && dead_push_line.has(t)) : lines[dead_push_line[t]] = "";
							if (!gres.pre.is_empty()) : lines.append("%s%s" % [ind, gres.pre]);
							lines.append("%s_s%d = %s" % [ind, t, gres.expr]);
							pushed_type_at = t; pushed_type = gres.type;
						else :
							lines.append("%s_s%d = As3Rt.getp(_s%d, %s)" % [ind, t, t, _quote_str(key_name)]);
			0x05, 0x61, 0x68: # setsuper / setproperty / initproperty
				var late : bool = _is_late_name(abc, inst.a);
				if (late) :
					sp = maxi(0, sp - 3);
					var rt : String = stack_types.get(sp, "");
					var it : String = stack_types.get(sp + 1, "");
					if (rt in ["Array", "__AS3__.vec.Vector"] && it in ["int", "uint"]) :
						lines.append("%sif _s%d is As3Data.As3Array:" % [ind, sp]);
						lines.append("%s\t_s%d.set_at(_s%d, _s%d)" % [ind, sp, sp + 1, sp + 2]);
						lines.append("%selse:" % ind);
						lines.append("%s\tAs3Rt.setp(_s%d, _s%d, _s%d)" % [ind, sp, sp + 1, sp + 2]);
					else :
						lines.append("%sAs3Rt.setp(_s%d, _s%d, _s%d)" % [ind, sp, sp + 1, sp + 2]);
				else :
					var ln : String = abc.local_name(inst.a);
					sp = maxi(0, sp - 2);
					var is_s : bool = self_slots.has(sp);
					var recv_t : String = self_type if is_s else stack_types.get(sp, "");
					var val_t : String = stack_types.get(sp + 1, "");
					var sres : Dictionary = _resolve_set(recv_t, ln, "_s%d" % sp, "_s%d" % (sp + 1), val_t, is_s) if !recv_t.is_empty() else {};
					if (!sres.is_empty()) :
						if (is_s && dead_push_line.has(sp)) : lines[dead_push_line[sp]] = "";
						if (!sres.pre.is_empty()) : lines.append("%s%s" % [ind, sres.pre]);
						lines.append("%s%s" % [ind, sres.stmt]);
					else :
						lines.append("%sAs3Rt.setp(_s%d, %s, _s%d)" % [ind, sp, _quote_str(ln), sp + 1]);
			0x6a: # deleteproperty
				var late : bool = _is_late_name(abc, inst.a);
				if (late) :
					sp = maxi(0, sp - 2);
					lines.append("%s_s%d = As3Rt.delp(_s%d, _s%d)" % [ind, sp, sp, sp + 1]);
					pushed_type_at = sp; pushed_type = "Boolean";
					sp += 1;
				else :
					var ln : String = abc.local_name(inst.a);
					var t : int = maxi(0, sp - 1);
					lines.append("%s_s%d = As3Rt.delp(_s%d, %s)" % [ind, t, t, _quote_str(ln)]);
					pushed_type_at = t; pushed_type = "Boolean";
			0x45, 0x46, 0x4c, 0x4e, 0x4f: # callproperty / callpropvoid / callproplex / callsuper / callsupervoid
				var ln : String = abc.local_name(inst.a);
				var qn : String = abc.qualified_name(inst.a);
				var argc : int = inst.b;
				var ret_val : bool = op in [0x45, 0x46, 0x4c];
				var is_super_call : bool = op in [0x45, 0x4e];
				var base_sp : int = maxi(0, sp - argc - 1);
				var args_arr := PackedStringArray();
				var arg_types : Array[String] = [];
				for k : int in range(argc) :
					args_arr.append("_s%d" % (base_sp + 1 + k));
					arg_types.append(stack_types.get(base_sp + 1 + k, ""));
				var args_str : String = ", ".join(args_arr);
				var is_s : bool = self_slots.has(base_sp);
				var recv_t : String = self_type if is_s else stack_types.get(base_sp, "");
				sp = base_sp;
				var cres : Dictionary = _resolve_call(recv_t, ln, "_s%d" % base_sp, args_arr, arg_types, is_s) if (!is_super_call && !recv_t.is_empty()) else {};
				if (!cres.is_empty()) :
					if (is_s && dead_push_line.has(base_sp)) : lines[dead_push_line[base_sp]] = "";
					if (!cres.pre.is_empty()) : lines.append("%s%s" % [ind, cres.pre]);
					if (ret_val) :
						lines.append("%s_s%d = %s" % [ind, sp, cres.expr]);
						pushed_type_at = sp; pushed_type = cres.type;
						sp += 1;
					else :
						lines.append("%s%s" % [ind, cres.stmt]);
				else :
					var call_expr : String = _emit_call_expr(ln, qn, base_sp, args_str, argc, is_super_call, ctx);
					if (ret_val) :
						lines.append("%s_s%d = %s" % [ind, sp, call_expr]);
						var rt_hint : String = _intrinsic_return_type(ln, qn, argc, is_super_call);
						if (!rt_hint.is_empty()) :
							pushed_type_at = sp; pushed_type = rt_hint;
						sp += 1;
					else :
						lines.append("%s%s" % [ind, call_expr]);
			0x41: # call
				var argc : int = inst.a;
				var base_sp : int = maxi(0, sp - argc - 2);
				var args_arr := PackedStringArray();
				for k : int in range(argc) : args_arr.append("_s%d" % (base_sp + 2 + k));
				sp = base_sp;
				lines.append("%s_s%d = (_s%d as Callable).callv([%s]) if _s%d is Callable else As3Rt.UNDEFINED" % [ind, sp, base_sp, ", ".join(args_arr), base_sp]);
				sp += 1;
			0x42: # construct
				var argc : int = inst.a;
				var base_sp : int = maxi(0, sp - argc - 1);
				var args_arr := PackedStringArray();
				for k : int in range(argc) : args_arr.append("_s%d" % (base_sp + 1 + k));
				var recv_t : String = stack_types.get(base_sp, "");
				sp = base_sp;
				lines.append("%s_s%d = _s%d.construct(_dom, [%s]) if (_s%d is Object && _s%d.has_method(&\"construct\")) else _dom.construct_by_name(As3Rt.to_str(_s%d), [%s])" % [
					ind, sp, base_sp, ", ".join(args_arr), base_sp, base_sp, base_sp, ", ".join(args_arr)
				]);
				if (recv_t.begins_with("static:")) :
					pushed_type_at = sp; pushed_type = recv_t.substr(7);
				sp += 1;
			0x4a: # constructprop
				var qn : String = abc.qualified_name(inst.a);
				var ln : String = abc.local_name(inst.a);
				var argc : int = inst.b;
				var base_sp : int = maxi(0, sp - argc - 1);
				var args_arr := PackedStringArray();
				for k : int in range(argc) : args_arr.append("_s%d" % (base_sp + 1 + k));
				var args_str : String = ", ".join(args_arr);
				sp = base_sp;
				if (_link.by_qname.has(qn) || qn.begins_with("flash.") || qn in ["Object", "Array", "RegExp", "XML", "XMLList", "Error", "TypeError", "RangeError", "ArgumentError", "__AS3__.vec.Vector"]) :
					if (dead_push_line.has(base_sp)) : lines[dead_push_line[base_sp]] = "";
					lines.append("%s_s%d = _dom.construct_by_name(%s, [%s])" % [ind, sp, _quote_str(qn), args_str]);
					if ((_link.by_qname.has(qn) && !_link.by_qname[qn].is_stub) || BUILTIN_TRAITS.has(qn)) :
						pushed_type_at = sp; pushed_type = qn;
				else :
					lines.append("%svar _cp%d : Variant = As3Rt.getp(_s%d, %s)" % [ind, i, base_sp, _quote_str(ln)]);
					lines.append("%s_s%d = _cp%d.construct(_dom, [%s]) if (_cp%d is Object && _cp%d.has_method(&\"construct\")) else _dom.construct_by_name(%s if (_cp%d == null || (_cp%d is StringName && _cp%d == As3Rt.UNDEFINED)) else As3Rt.to_str(_cp%d), [%s])" % [
						ind, sp, i, args_str, i, i, _quote_str(qn), i, i, i, i, args_str
					]);
				sp += 1;
			0x49: # constructsuper
				var argc : int = inst.a;
				var base_sp : int = maxi(0, sp - argc - 1);
				var args_arr := PackedStringArray();
				for k : int in range(argc) : args_arr.append("_s%d" % (base_sp + 1 + k));
				sp = base_sp;
				if (_has_aot_ancestor(ctx.desc)) :
					lines.append("%ssuper._as3_init([%s])" % [ind, ", ".join(args_arr)]);
			0x32: # hasnext2
				if (inst.a < cur_local_types.size()) : cur_local_types[inst.a] = "";
				if (inst.b < cur_local_types.size()) : cur_local_types[inst.b] = "int";
				lines.append("%svar _hn%d : Array = As3Rt.enum_keys(_l%d)" % [ind, i, inst.a]);
				lines.append("%svar _ni%d : int = As3Rt.i32(_l%d) + 1" % [ind, i, inst.b]);
				lines.append("%sif _ni%d >= 1 && _ni%d <= _hn%d.size(): _l%d = _ni%d; _s%d = true" % [ind, i, i, i, inst.b, i, sp]);
				lines.append("%selse: _l%d = null; _l%d = 0; _s%d = false" % [ind, inst.a, inst.b, sp]);
				pushed_type_at = sp; pushed_type = "Boolean";
				sp += 1;
			0x23: # nextvalue
				sp = maxi(0, sp - 2);
				lines.append("%svar _nv%d : Array = As3Rt.enum_values(_s%d); var _nvi%d : int = As3Rt.i32(_s%d) - 1" % [ind, i, sp, i, sp + 1]);
				lines.append("%s_s%d = _nv%d[_nvi%d] if _nvi%d >= 0 && _nvi%d < _nv%d.size() else As3Rt.UNDEFINED" % [ind, sp, i, i, i, i, i]);
				sp += 1;
			0x1e: # nextname
				sp = maxi(0, sp - 2);
				lines.append("%svar _nn%d : Array = As3Rt.enum_keys(_s%d); var _nni%d : int = As3Rt.i32(_s%d) - 1" % [ind, i, sp, i, sp + 1]);
				lines.append("%s_s%d = _nn%d[_nni%d] if _nni%d >= 0 && _nni%d < _nn%d.size() else As3Rt.UNDEFINED" % [ind, sp, i, i, i, i, i]);
				sp += 1;
			0x47: # returnvoid
				lines.append("%s%s" % [ind, ret_void]);
				terminated = true;
			0x48: # returnvalue
				sp = maxi(0, sp - 1);
				var result : String = "_s%d" % sp if stack_types.get(sp, "") == ctx.return_type else _primitive_coercion("_s%d" % sp, ctx.return_type);
				if (ctx.is_ctor || ctx.get("is_void_ret", false)) :
					lines.append("%sreturn" % ind);
				else :
					lines.append("%sreturn %s" % [ind, result]);
				terminated = true;
			0x03: # throw
				sp = maxi(0, sp - 1);
				lines.append("%s_dom.raise(_s%d); %s" % [ind, sp, ret_void]);
				terminated = true;
			0x10: # jump
				var tb : int = inst.target_block;
				if (tb <= block.id) :
					lines.append("%s_dom.fuel -= 1" % ind);
					lines.append("%sif _dom.fuel <= 0 && _dom.check_timeout():" % ind);
					lines.append("%s\t%s" % [ind, ret_void]);
				lines.append("%s_pc = %d" % [ind, tb]);
				lines.append("%scontinue" % ind);
				terminated = true;
			0x11, 0x12: # iftrue / iffalse
				sp = maxi(0, sp - 1);
				var cond_t : String = stack_types.get(sp, "");
				var cond : String;
				if (cond_t == "Boolean") :
					cond = "_s%d" % sp if op == 0x11 else "!_s%d" % sp;
				else :
					cond = "As3Rt.truthy(_s%d)" % sp if op == 0x11 else "!As3Rt.truthy(_s%d)" % sp;
				var tb : int = inst.target_block;
				lines.append("%sif %s:" % [ind, cond]);
				if (tb <= block.id) :
					lines.append("%s\t_dom.fuel -= 1" % ind);
					lines.append("%s\tif _dom.fuel <= 0 && _dom.check_timeout():" % ind);
					lines.append("%s\t\t%s" % [ind, ret_void]);
				lines.append("%s\t_pc = %d" % [ind, tb]);
				lines.append("%s\tcontinue" % ind);
			0x0c, 0x0d, 0x0e, 0x0f, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a: # conditional cmp jumps
				sp = maxi(0, sp - 2);
				var cond : String = _cmp_cond(op, "_s%d" % sp, "_s%d" % (sp + 1), stack_types.get(sp, ""), stack_types.get(sp + 1, ""));
				var tb : int = inst.target_block;
				lines.append("%sif %s:" % [ind, cond]);
				if (tb <= block.id) :
					lines.append("%s\t_dom.fuel -= 1" % ind);
					lines.append("%s\tif _dom.fuel <= 0 && _dom.check_timeout():" % ind);
					lines.append("%s\t\t%s" % [ind, ret_void]);
				lines.append("%s\t_pc = %d" % [ind, tb]);
				lines.append("%s\tcontinue" % ind);
			0x1b: # lookupswitch
				sp = maxi(0, sp - 1);
				var sw_expr : String = "_s%d" % sp if stack_types.get(sp, "") == "int" else "As3Rt.i32(_s%d)" % sp;
				lines.append("%smatch %s:" % [ind, sw_expr]);
				for ci : int in range(inst.case_blocks.size()) :
					lines.append("%s\t%d: _pc = %d; continue" % [ind, ci, inst.case_blocks[ci]]);
				lines.append("%s\t_: _pc = %d; continue" % [ind, inst.default_block]);
				terminated = true;
			0x58: # newclass (script init)
				sp = maxi(0, sp - 1);
				lines.append("%s_s%d = null" % [ind, sp]); sp += 1;
			_:
				_errors.append("Unsupported AOT opcode 0x%02x in %s" % [op, ctx.desc.qname]);
				lines.append("%s%s" % [ind, ret_void]);
				terminated = true;
				break;
		# Maintain self_slots & stack_types tracking, and record max stack register used
		var hi_sp : int = maxi(prev_sp, sp);
		if (hi_sp > ctx.max_sp) :
			ctx.max_sp = hi_sp;
		if (op != 0x2b) :
			var top_modified : int = mini(prev_sp, sp);
			if (sp <= prev_sp && !(op in [0x02, 0x08, 0x09, 0x1d, 0x29, 0x30, 0x63, 0x92, 0x94, 0xc2, 0xc3, 0xd4, 0xd5, 0xd6, 0xd7])) :
				top_modified = maxi(0, sp - 1);
			for sk : int in self_slots.keys() :
				if (sk >= top_modified) :
					self_slots.erase(sk);
			if (pushed_self_at >= 0) :
				self_slots[pushed_self_at] = true;
			for sk : int in stack_types.keys() :
				if (sk >= top_modified) :
					stack_types.erase(sk);
			if (pushed_type_at >= 0 && !pushed_type.is_empty()) :
				stack_types[pushed_type_at] = pushed_type;
			for sk : int in dead_push_line.keys() :
				if (sk >= top_modified && !(op in [0x5d, 0x5e, 0x60, 0x62, 0xd0] && sk == sp - 1)) :
					dead_push_line.erase(sk);

	if (!terminated && !single_block) :
		lines.append("%s_pc = %d" % [ind, block.id + 1]);
	var exit_live_sp : int = 0;
	if (!single_block) :
		var last_op : int = ops[block.end - 1].op if block.end > block.start else 0;
		if (!(terminated && last_op in [0x47, 0x48, 0x03])) :
			exit_live_sp = sp;
	_fold_block_lines(lines, start_line, ind, exit_live_sp);

static func _fold_block_lines(lines : PackedStringArray, start_line : int, ind : String, exit_live_sp : int) -> void :
	var n : int = lines.size();
	if (n - start_line < 2) :
		return;
	var ind_len : int = ind.length();
	for _pass : int in range(3) :
		var changed : bool = false;
		for idx : int in range(start_line, n) :
			var line : String = lines[idx];
			if (line.is_empty() || !line.begins_with(ind)) :
				continue;
			if (line.length() > ind_len && line[ind_len] == "\t") :
				continue;
			var s : String = line.substr(ind_len);
			if (!s.begins_with("_s") || s.contains(";")) :
				continue;
			var eq : int = s.find(" = ");
			if (eq < 3) :
				continue;
			var reg : String = s.substr(0, eq);
			var reg_num_s : String = reg.substr(2);
			if (!reg_num_s.is_valid_int()) :
				continue;
			var reg_idx : int = int(reg_num_s);
			var rhs : String = s.substr(eq + 3);
			if (rhs.is_empty() || rhs.length() > 120) :
				continue;
			var kind : int = _classify_rhs(rhs); # 0=literal, 1=local, 2=field, 3=any

			# Scan forward to find all uses of `reg` before it is overwritten or block ends.
			var first_next : int = -1;
			var use_line : int = -1;
			var use_is_redef : bool = false;
			var use_count : int = 0;
			var total_use_lines : int = 0;
			var redefined : bool = false;
			var escaped : bool = false;
			var invalidated : bool = false;
			var use_invalidated : bool = false;
			for j : int in range(idx + 1, n) :
				var lj : String = lines[j];
				if (lj.is_empty()) :
					continue;
				if (first_next < 0) :
					first_next = j;
				var same_ind : bool = lj.begins_with(ind) && (lj.length() <= ind_len || lj[ind_len] != "\t");
				var sj : String = lj.substr(ind_len) if same_ind else lj.strip_edges(true, false);
				if (!same_ind && sj == "continue") :
					escaped = true;
					break;
				var is_redef : bool = same_ind && sj.begins_with(reg + " = ") && !sj.contains(";");
				var search_str : String = sj.substr(reg.length() + 3) if is_redef else lj;
				var c : int = _count_reg(search_str, reg);
				if (c > 0) :
					total_use_lines += 1;
					use_line = j;
					use_is_redef = is_redef;
					use_count = c;
					if (invalidated) :
						use_invalidated = true;
					if (total_use_lines > 1) :
						break;
				if (is_redef) :
					redefined = true;
					break;
				# Check if line j could invalidate `rhs` for later lines (do NOT break: must finish counting uses)
				if (!invalidated) :
					if (kind == 1) :
						if (rhs != "_l0" && (sj.begins_with(rhs + " = ") || sj.contains("; " + rhs + " = ") || sj.contains(" " + rhs + " = "))) :
							invalidated = true;
					elif (kind == 2) :
						if (sj.contains("(") || sj.begins_with(rhs + " = ") || sj.contains("." + rhs + " = ") || sj.contains(";")) :
							invalidated = true;

			if (escaped) :
				continue;
			if (total_use_lines == 0) :
				if ((redefined || reg_idx >= exit_live_sp) && kind <= 2) :
					lines[idx] = "";
					changed = true;
				continue;
			if (total_use_lines > 1 || use_invalidated || (!redefined && reg_idx < exit_live_sp)) :
				continue;

			var target_line : String = lines[use_line];
			var target_same_ind : bool = target_line.begins_with(ind) && (target_line.length() <= ind_len || target_line[ind_len] != "\t");
			var target_s : String = target_line.substr(ind_len) if target_same_ind else target_line.strip_edges(true, false);

			if (kind <= 2) :
				# Atom fold (literal, local, or own field)
				if (kind == 0 && _reg_has_dot_access(target_line, reg)) :
					continue;
				var repl : String = ("(" + rhs + ")") if rhs.begins_with("-") else rhs;
				lines[use_line] = _replace_reg_in_line(target_line, reg, repl, use_is_redef, ind_len);
				lines[idx] = "";
				changed = true;
			elif (use_line == first_next && use_count == 1 && target_same_ind) :
				# Arbitrary expression fold into immediate next line if evaluation order is preserved.
				# Avoid nesting ternary expressions (`a if b else c`), which trigger quadratic
				# type-checking in Godot's GDScriptAnalyzer on large methods.
				var is_bare_sink : bool = (target_s.ends_with(" = " + reg) && !target_s.contains(";")) || target_s == ("return " + reg);
				if (!is_bare_sink && (rhs.contains(" if ") || target_s.contains(" if "))) :
					continue;
				var body_part : String = target_s.substr(reg.length() + 3) if use_is_redef else target_s;
				var pos : int = _find_reg(body_part, reg, 0);
				if (pos < 0) :
					continue;
				var prefix : String = body_part.substr(0, pos);
				# Ensure no completed call or earlier statement precedes `reg`
				if (prefix.contains(")") || prefix.contains(";")) :
					continue;
				var repl : String = rhs if (is_bare_sink || !rhs.contains(" ")) else ("(" + rhs + ")");
				lines[use_line] = _replace_reg_in_line(target_line, reg, repl, use_is_redef, ind_len);
				lines[idx] = "";
				changed = true;
		if (!changed) :
			break;

static func _classify_rhs(rhs : String) -> int :
	if (rhs == "null" || rhs == "true" || rhs == "false" || rhs == "NAN" || rhs == "INF" || rhs == "-INF" || rhs == "PI" || rhs == "As3Rt.UNDEFINED" || rhs == "self") :
		return 0;
	if (rhs.is_valid_int() || rhs.is_valid_float()) :
		return 0;
	if (rhs.begins_with("\"") && rhs.ends_with("\"") && rhs.length() >= 2) :
		# Verify single string literal (no unescaped internal quote)
		var inner : String = rhs.substr(1, rhs.length() - 2);
		var escaped : bool = false;
		var ok : bool = true;
		for ci : int in range(inner.length()) :
			var ch : String = inner[ci];
			if (escaped) : escaped = false;
			elif (ch == "\\") : escaped = true;
			elif (ch == "\"") : ok = false; break;
		if (ok) : return 0;
	if (rhs.begins_with("_l") && rhs.substr(2).is_valid_int()) :
		return 1;
	if (rhs.begins_with("f_") && rhs.length() > 2 && _is_plain_ident(rhs)) :
		return 2;
	return 3;

static func _is_plain_ident(s : String) -> bool :
	for ci : int in range(s.length()) :
		var u : int = s.unicode_at(ci);
		if (!((u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95)) :
			return false;
	return true;

static func _is_ident_char(u : int) -> bool :
	return (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95;

static func _find_reg(text : String, reg : String, from : int) -> int :
	var rlen : int = reg.length();
	var tlen : int = text.length();
	var pos : int = text.find(reg, from);
	while pos >= 0 :
		var prev_ok : bool = pos == 0 || !_is_ident_char(text.unicode_at(pos - 1));
		var next_ok : bool = pos + rlen >= tlen || !_is_ident_char(text.unicode_at(pos + rlen));
		if (prev_ok && next_ok) :
			return pos;
		pos = text.find(reg, pos + rlen);
	return -1;

static func _count_reg(text : String, reg : String) -> int :
	var cnt : int = 0;
	var pos : int = _find_reg(text, reg, 0);
	while pos >= 0 :
		cnt += 1;
		pos = _find_reg(text, reg, pos + reg.length());
	return cnt;

static func _reg_has_dot_access(text : String, reg : String) -> bool :
	var rlen : int = reg.length();
	var tlen : int = text.length();
	var pos : int = _find_reg(text, reg, 0);
	while pos >= 0 :
		if (pos + rlen < tlen && text[pos + rlen] == ".") :
			return true;
		pos = _find_reg(text, reg, pos + rlen);
	return false;

static func _replace_reg_in_line(line : String, reg : String, repl : String, rhs_only : bool, ind_len : int) -> String :
	var start_at : int = (ind_len + reg.length() + 3) if rhs_only else 0;
	var head : String = line.substr(0, start_at);
	var tail : String = line.substr(start_at);
	var out : String = "";
	var cur : int = 0;
	var pos : int = _find_reg(tail, reg, 0);
	while pos >= 0 :
		out += tail.substr(cur, pos - cur) + repl;
		cur = pos + reg.length();
		pos = _find_reg(tail, reg, cur);
	return head + out + tail.substr(cur);

static func _collect_used_stack_regs(body_lines : PackedStringArray) -> Dictionary :
	var used : Dictionary = {};
	for line : String in body_lines :
		if (line.is_empty()) :
			continue;
		var pos : int = line.find("_s");
		var llen : int = line.length();
		while pos >= 0 :
			var prev_ok : bool = pos == 0 || !_is_ident_char(line.unicode_at(pos - 1));
			if (prev_ok && pos + 2 < llen) :
				var d : int = pos + 2;
				while d < llen && line.unicode_at(d) >= 48 && line.unicode_at(d) <= 57 :
					d += 1;
				if (d > pos + 2 && (d >= llen || !_is_ident_char(line.unicode_at(d)))) :
					used[int(line.substr(pos + 2, d - pos - 2))] = true;
			pos = line.find("_s", pos + 2);
	return used;

func _emit_call_expr(ln : String, qn : String, base_sp : int, args_str : String, argc : int,
		is_super : bool, ctx : Dictionary) -> String :
	if (ln == "getLocal" && !is_super && argc >= 1) :
		return "(_dom.get_shared_object(As3Rt.to_str(_s%d)) if (_s%d is String && _s%d == \"flash.net.SharedObject\") else As3Rt.callp(_s%d, \"getLocal\", [%s]))" % [
			base_sp + 1, base_sp, base_sp, base_sp, args_str
		];
	if (ln in ["hide", "show"] && !is_super && argc == 0) :
		return "(null if (_s%d is String && _s%d == \"flash.ui.Mouse\") else As3Rt.callp(_s%d, %s, []))" % [
			base_sp, base_sp, base_sp, _quote_str(ln)
		];
	if (ln == "trace" && !is_super) :
		return "_dom.do_trace([%s])" % args_str;
	if (qn == "flash.utils.getTimer" && !is_super && argc == 0) :
		return "_dom.virtual_ms";
	if (qn == "flash.utils.getDefinitionByName" && !is_super && argc == 1) :
		return "_dom.get_definition(As3Rt.to_str(_s%d))" % (base_sp + 1);
	if (ln == "int" && !is_super && argc == 1) :
		return "As3Rt.i32(_s%d)" % (base_sp + 1);
	if (ln == "uint" && !is_super && argc == 1) :
		return "As3Rt.u32(_s%d)" % (base_sp + 1);
	if (ln == "Number" && !is_super && argc == 1) :
		return "As3Rt.num(_s%d)" % (base_sp + 1);
	if (ln == "Boolean" && !is_super && argc == 1) :
		return "As3Rt.truthy(_s%d)" % (base_sp + 1);
	if (ln == "String" && !is_super && argc == 1) :
		return "As3Rt.to_str(_s%d)" % (base_sp + 1);
	if (ln == "parseFloat" && !is_super && argc >= 1) :
		return "As3Rt.parse_float(As3Rt.to_str(_s%d))" % (base_sp + 1);
	if (ln == "parseInt" && !is_super && argc >= 1) :
		return "As3Rt.parse_int(As3Rt.to_str(_s%d), %s)" % [base_sp + 1, "As3Rt.i32(_s%d)" % (base_sp + 2) if argc >= 2 else "0"];
	if (ln == "isNaN" && !is_super && argc == 1) :
		return "is_nan(As3Rt.num(_s%d))" % (base_sp + 1);
	if (ln == "isFinite" && !is_super && argc == 1) :
		return "is_finite(As3Rt.num(_s%d))" % (base_sp + 1);
	# Math intrinsics (inlined directly when receiver is "Math")
	if (!is_super && ln in ["abs", "sin", "cos", "tan", "atan", "sqrt", "floor", "ceil", "round", "exp", "log", "atan2", "pow", "min", "max", "random"]) :
		var math_call : String = _math_intrinsic(ln, base_sp, argc);
		if (!math_call.is_empty()) :
			return "(%s if (_s%d is String && _s%d == \"Math\") else As3Rt.callp(_s%d, %s, [%s]))" % [
				math_call, base_sp, base_sp, base_sp, _quote_str(ln), args_str
			];
	if (is_super && _has_aot_ancestor(ctx.desc)) :
		return "super.m_%s(%s)" % [Linker.sanitize_ident(ln), args_str];
	return "As3Rt.callp(_s%d, %s, [%s])" % [base_sp, _quote_str(ln), args_str];

func _math_intrinsic(name : String, base_sp : int, argc : int) -> String :
	var a0 : String = "As3Rt.num(_s%d)" % (base_sp + 1) if argc >= 1 else "0.0";
	var a1 : String = "As3Rt.num(_s%d)" % (base_sp + 2) if argc >= 2 else "0.0";
	match name :
		"abs": return "absf(%s)" % a0;
		"sin": return "sin(%s)" % a0;
		"cos": return "cos(%s)" % a0;
		"tan": return "tan(%s)" % a0;
		"atan": return "atan(%s)" % a0;
		"sqrt": return "sqrt(%s)" % a0;
		"floor": return "floorf(%s)" % a0;
		"ceil": return "ceilf(%s)" % a0;
		"round": return "As3Rt.math_round(%s)" % a0;
		"exp": return "exp(%s)" % a0;
		"log": return "log(%s)" % a0;
		"atan2": return "atan2(%s, %s)" % [a0, a1];
		"pow": return "pow(%s, %s)" % [a0, a1];
		"min": return "minf(%s, %s)" % [a0, a1] if argc == 2 else "";
		"max": return "maxf(%s, %s)" % [a0, a1] if argc == 2 else "";
		"random": return "randf()";
	return "";

func _cmp_cond(op : int, l : String, r : String, tl : String = "", tr : String = "") -> String :
	var both_num : bool = _is_num_type(tl) && _is_num_type(tr);
	match op :
		0x13: return "As3Rt.eq(%s, %s, false)" % [l, r];
		0x14: return "!As3Rt.eq(%s, %s, false)" % [l, r];
		0x19: return "As3Rt.eq(%s, %s, true)" % [l, r];
		0x1a: return "!As3Rt.eq(%s, %s, true)" % [l, r];
		0x15: return "%s < %s" % [l, r] if both_num else "As3Rt.lt(%s, %s)" % [l, r];
		0x16: return "%s <= %s" % [l, r] if both_num else "As3Rt.le(%s, %s)" % [l, r];
		0x17: return "%s > %s" % [l, r] if both_num else "As3Rt.lt(%s, %s)" % [r, l];
		0x18: return "%s >= %s" % [l, r] if both_num else "As3Rt.le(%s, %s)" % [r, l];
		0x0c: return "!(%s < %s)" % [l, r] if both_num else "!As3Rt.lt(%s, %s)" % [l, r];
		0x0d: return "!(%s <= %s)" % [l, r] if both_num else "!As3Rt.le(%s, %s)" % [l, r];
		0x0e: return "!(%s > %s)" % [l, r] if both_num else "!As3Rt.lt(%s, %s)" % [r, l];
		0x0f: return "!(%s >= %s)" % [l, r] if both_num else "!As3Rt.le(%s, %s)" % [r, l];
	return "false";

static func _is_num_type(t : String) -> bool :
	return t == "int" || t == "uint" || t == "Number";

static func _lit_type(lit : String) -> String :
	if (lit.begins_with("\"")) : return "String";
	if (lit == "true" || lit == "false") : return "Boolean";
	if (lit == "NAN" || lit == "INF" || lit == "-INF" || lit == "PI" || lit.contains(".") || lit.contains("e") || lit.contains("E")) :
		return "Number";
	return "int";

static func _intrinsic_return_type(ln : String, qn : String, argc : int, is_super : bool) -> String :
	if (is_super) : return "";
	if (qn == "flash.utils.getTimer" && argc == 0) : return "int";
	match ln :
		"int": return "int" if argc == 1 else "";
		"uint": return "uint" if argc == 1 else "";
		"Number": return "Number" if argc == 1 else "";
		"Boolean": return "Boolean" if argc == 1 else "";
		"String": return "String" if argc == 1 else "";
		"parseFloat": return "Number" if argc >= 1 else "";
		"parseInt": return "Number" if argc >= 1 else "";
		"isNaN", "isFinite": return "Boolean" if argc == 1 else "";
		"abs", "sin", "cos", "tan", "atan", "sqrt", "floor", "ceil", "round", "exp", "log", "atan2", "pow", "min", "max", "random":
			return "Number";
	return "";

static func _join_types(a : String, b : String) -> String :
	if (a.is_empty()) : return b;
	if (b.is_empty()) : return a;
	if (a == "*" || b == "*") : return "*";
	if (a == b) : return a;
	if (a == "null") : return b if !_is_num_type(b) && b != "Boolean" else "*";
	if (b == "null") : return a if !_is_num_type(a) && a != "Boolean" else "*";
	return "*";

func _normalize_type(t : String) -> String :
	if (t.is_empty() || t == "*" || t == "Object" || t == "null" || t == "void") :
		return "";
	if (t in ["int", "uint", "Number", "Boolean", "String", "Array", "__AS3__.vec.Vector"]) :
		return t;
	if (t.begins_with("__AS3__.vec.Vector.")) :
		return "__AS3__.vec.Vector";
	if (BUILTIN_TRAITS.has(t)) :
		return t;
	if (t.begins_with("static:")) :
		var qn : String = t.substr(7);
		if (_link.by_qname.has(qn) && !_link.by_qname[qn].is_stub) :
			return t;
		return "";
	if (_link.by_qname.has(t) && !_link.by_qname[t].is_stub) :
		return t;
	if (_link.get("iface_traits", {}).has(t)) :
		return t;
	return "";

func _infer_local_types(abc : Abc, minfo : Dictionary, ops : Array, desc : Dictionary, is_static : bool, num_locals : int) -> Array[String] :
	var out : Array[String] = [];
	out.resize(num_locals);
	out.fill("");
	var qn_self : String = desc.get("qname", "");
	if (!qn_self.is_empty() && qn_self != "<script>") :
		out[0] = ("static:" + qn_self) if is_static else qn_self;
	var pcount : int = minfo.parameters.size();
	for p : int in range(pcount) :
		if (p + 1 < num_locals) :
			out[p + 1] = _normalize_type(abc.qualified_name(minfo.parameters[p]));

	var written : Array[String] = [];
	written.resize(num_locals);
	written.fill("");
	for i : int in range(ops.size()) :
		var inst : Dictionary = ops[i];
		var op : int = inst.op;
		if (op == 0x63 || (op >= 0xd4 && op <= 0xd7)) :
			var li : int = inst.a if op == 0x63 else op - 0xd4;
			if (li >= num_locals) : continue;
			var wt : String = "*";
			if (i > 0) :
				var prev : Dictionary = ops[i - 1];
				match prev.op :
					0x80, 0x86, 0x4a:
						var qn : String = _normalize_type(abc.qualified_name(prev.a));
						wt = qn if !qn.is_empty() else "*";
					0x20: wt = "null";
					0x24, 0x25, 0x2d, 0x73, 0x83, 0xc0, 0xc1, 0xc4, 0xc5, 0xc6, 0xc7: wt = "int";
					0x2e, 0x74, 0x88: wt = "uint";
					0x28, 0x2f, 0x75, 0x84: wt = "Number";
					0x26, 0x27, 0x76, 0x81: wt = "Boolean";
					0x2c, 0x70, 0x85: wt = "String";
					0x56: wt = "Array";
			written[li] = _join_types(written[li], wt);
		elif (op == 0x92 || op == 0x94) :
			if (inst.a < num_locals) : written[inst.a] = _join_types(written[inst.a], "Number");
		elif (op == 0xc2 || op == 0xc3) :
			if (inst.a < num_locals) : written[inst.a] = _join_types(written[inst.a], "int");
		elif (op == 0x32) :
			if (inst.a < num_locals) : written[inst.a] = "*";
			if (inst.b < num_locals) : written[inst.b] = _join_types(written[inst.b], "int");

	for li : int in range(1, num_locals) :
		if (!written[li].is_empty()) :
			out[li] = _normalize_type(_join_types(out[li], written[li]));
	return out;

func _resolve_get(recv_type : String, key_name : String, recv_expr : String, is_self : bool) -> Dictionary :
	var safe : String = Linker.sanitize_ident(key_name);
	if (recv_type.begins_with("static:")) :
		var qn : String = recv_type.substr(7);
		var cur : Dictionary = _link.by_qname.get(qn, {});
		if (cur.is_empty() || cur.is_stub) : return {};
		var pre : String = "" if is_self else ("if !%s._cinit_done: %s._ensure_cinit()" % [recv_expr, recv_expr]);
		var pfx : String = "" if is_self else (recv_expr + ".");
		if (cur.static_getters.has(key_name)) :
			var mid : int = cur.static_getters[key_name];
			var rt : String = _normalize_type(cur.abc.qualified_name(cur.abc.methods[mid].return_type));
			return {"pre": pre, "expr": "%s_g_%s()" % [pfx, safe], "type": rt};
		if (cur.static_slots.has(key_name)) :
			var st : String = _normalize_type(cur.static_slots[key_name].get("type", "*"));
			return {"pre": pre, "expr": "%sf_%s" % [pfx, safe], "type": st};
		if (cur.static_methods.has(key_name)) :
			var obj : String = "self" if is_self else recv_expr;
			return {"pre": pre, "expr": "As3Rt.bind_method(%s, &\"m_%s\")" % [obj, safe], "type": ""};
		return {};

	# Walk user class hierarchy in current shard
	var cur_qn : String = recv_type;
	var gd_guard : String = "";
	var guard : int = 0;
	while _link.by_qname.has(cur_qn) && !_link.by_qname[cur_qn].is_stub && guard < 16 :
		var cur : Dictionary = _link.by_qname[cur_qn];
		if (gd_guard.is_empty()) : gd_guard = "As3Object";
		if (cur.inst_getters.has(key_name)) :
			var mid : int = cur.inst_getters[key_name];
			var rt : String = _normalize_type(cur.abc.qualified_name(cur.abc.methods[mid].return_type));
			var ex : String = ("_g_%s()" % safe) if is_self else ("(%s._g_%s() if %s is %s else %s)" % [recv_expr, safe, recv_expr, gd_guard, _null_fallback(rt)]);
			return {"pre": "", "expr": ex, "type": rt};
		if (cur.inst_slots.has(key_name)) :
			var st : String = _normalize_type(cur.inst_slots[key_name].get("type", "*"));
			var ex : String = ("f_%s" % safe) if is_self else ("(%s.f_%s if %s is %s else %s)" % [recv_expr, safe, recv_expr, gd_guard, _null_fallback(st)]);
			return {"pre": "", "expr": ex, "type": st};
		if (cur.inst_methods.has(key_name)) :
			var ex : String = ("As3Rt.bind_method(self, &\"m_%s\")" % safe) if is_self else ("(As3Rt.bind_method(%s, &\"m_%s\") if %s is %s else As3Rt.UNDEFINED)" % [recv_expr, safe, recv_expr, gd_guard]);
			return {"pre": "", "expr": ex, "type": ""};
		cur_qn = cur.super_qname;
		guard += 1;

	# Walk built-in kernel hierarchy
	var b_qn : String = cur_qn;
	guard = 0;
	while BUILTIN_TRAITS.has(b_qn) && guard < 16 :
		var bt : Dictionary = BUILTIN_TRAITS[b_qn];
		var bgd : String = gd_guard if !gd_guard.is_empty() else bt.gd;
		if (b_qn in ["Array", "__AS3__.vec.Vector"] && key_name == "length") :
			return {"pre": "", "expr": "(%s.elements.size() if %s is As3Data.As3Array else As3Rt.i32(As3Rt.getp(%s, \"length\")))" % [recv_expr, recv_expr, recv_expr], "type": "int"};
		if (bt.getters.has(key_name)) :
			var rt : String = _normalize_type(bt.getters[key_name]);
			var ex : String = ("_g_%s()" % safe) if is_self else ("(%s._g_%s() if %s is %s else %s)" % [recv_expr, safe, recv_expr, bgd, _null_fallback(rt)]);
			return {"pre": "", "expr": ex, "type": rt};
		if (bt.slots.has(key_name)) :
			var st : String = _normalize_type(bt.slots[key_name]);
			var ex : String = ("f_%s" % safe) if is_self else ("(%s.f_%s if %s is %s else %s)" % [recv_expr, safe, recv_expr, bgd, _null_fallback(st)]);
			return {"pre": "", "expr": ex, "type": st};
		b_qn = bt.get("super", "");
		guard += 1;
	var if_traits : Dictionary = _link.get("iface_traits", {});
	if (if_traits.has(recv_type)) :
		var q : Array[String] = [recv_type];
		var seen : Dictionary = {};
		while !q.is_empty() :
			var iqn : String = q.pop_front();
			if (seen.has(iqn) || !if_traits.has(iqn)) : continue;
			seen[iqn] = true;
			var it : Dictionary = if_traits[iqn];
			if (it.getters.has(key_name)) :
				var mid : int = it.getters[key_name];
				var rt : String = _normalize_type(it.abc.qualified_name(it.abc.methods[mid].return_type));
				var ex : String = "(%s._g_%s() if %s is As3Object else %s)" % [recv_expr, safe, recv_expr, _null_fallback(rt)];
				return {"pre": "", "expr": ex, "type": rt};
			for sqn : String in it.supers :
				q.append(sqn);
	return {};

func _resolve_set(recv_type : String, key_name : String, recv_expr : String, val_expr : String, val_type : String, is_self : bool) -> Dictionary :
	var safe : String = Linker.sanitize_ident(key_name);
	if (recv_type.begins_with("static:")) :
		var qn : String = recv_type.substr(7);
		var cur : Dictionary = _link.by_qname.get(qn, {});
		if (cur.is_empty() || cur.is_stub) : return {};
		var pre : String = "" if is_self else ("if !%s._cinit_done: %s._ensure_cinit()" % [recv_expr, recv_expr]);
		var pfx : String = "" if is_self else (recv_expr + ".");
		if (cur.static_setters.has(key_name)) :
			return {"pre": pre, "stmt": "%s_s_%s(%s)" % [pfx, safe, val_expr]};
		if (cur.static_slots.has(key_name)) :
			var stype : String = cur.static_slots[key_name].get("type", "*");
			var cv : String = _coerce_slot_write(val_expr, val_type, stype);
			return {"pre": pre, "stmt": "%sf_%s = %s" % [pfx, safe, cv]};
		return {};

	var cur_qn : String = recv_type;
	var gd_guard : String = "";
	var guard : int = 0;
	while _link.by_qname.has(cur_qn) && !_link.by_qname[cur_qn].is_stub && guard < 16 :
		var cur : Dictionary = _link.by_qname[cur_qn];
		if (gd_guard.is_empty()) : gd_guard = "As3Object";
		if (cur.inst_setters.has(key_name)) :
			var st : String = ("_s_%s(%s)" % [safe, val_expr]) if is_self else ("if %s is %s: %s._s_%s(%s)" % [recv_expr, gd_guard, recv_expr, safe, val_expr]);
			return {"pre": "", "stmt": st};
		if (cur.inst_slots.has(key_name)) :
			var stype : String = cur.inst_slots[key_name].get("type", "*");
			var cv : String = _coerce_slot_write(val_expr, val_type, stype);
			var need_wb : bool = !_is_leaf_type_name(stype) && !(val_type in ["null", "int", "uint", "Number", "Boolean", "String"]);
			if (is_self) :
				var pre_wb : String = ("if As3Object._write_collector != null: _gc_write(%s)" % cv) if need_wb else "";
				return {"pre": pre_wb, "stmt": "f_%s = %s" % [safe, cv]};
			var st : String = ("if %s is %s: %s._gc_write(%s); %s.f_%s = %s" % [recv_expr, gd_guard, recv_expr, cv, recv_expr, safe, cv]) if need_wb else ("if %s is %s: %s.f_%s = %s" % [recv_expr, gd_guard, recv_expr, safe, cv]);
			return {"pre": "", "stmt": st};
		cur_qn = cur.super_qname;
		guard += 1;

	var b_qn : String = cur_qn;
	guard = 0;
	while BUILTIN_TRAITS.has(b_qn) && guard < 16 :
		var bt : Dictionary = BUILTIN_TRAITS[b_qn];
		var bgd : String = gd_guard if !gd_guard.is_empty() else bt.gd;
		if (bt.setters.has(key_name)) :
			var pt : String = bt.setters[key_name];
			var cv : String = _coerce_builtin_arg(val_expr, val_type, pt);
			var st : String = ("_s_%s(%s)" % [safe, cv]) if is_self else ("if %s is %s: %s._s_%s(%s)" % [recv_expr, bgd, recv_expr, safe, cv]);
			return {"pre": "", "stmt": st};
		if (bt.slots.has(key_name)) :
			var pt : String = bt.slots[key_name];
			var cv : String = _coerce_builtin_arg(val_expr, val_type, pt);
			var st : String = ("f_%s = %s" % [safe, cv]) if is_self else ("if %s is %s: %s.f_%s = %s" % [recv_expr, bgd, recv_expr, safe, cv]);
			return {"pre": "", "stmt": st};
		b_qn = bt.get("super", "");
		guard += 1;
	var if_traits : Dictionary = _link.get("iface_traits", {});
	if (if_traits.has(recv_type)) :
		var q : Array[String] = [recv_type];
		var seen : Dictionary = {};
		while !q.is_empty() :
			var iqn : String = q.pop_front();
			if (seen.has(iqn) || !if_traits.has(iqn)) : continue;
			seen[iqn] = true;
			var it : Dictionary = if_traits[iqn];
			if (it.setters.has(key_name)) :
				var st : String = "if %s is As3Object: %s._s_%s(%s)" % [recv_expr, recv_expr, safe, val_expr];
				return {"pre": "", "stmt": st};
			for sqn : String in it.supers :
				q.append(sqn);
	return {};

func _resolve_call(recv_type : String, ln : String, recv_expr : String, args_arr : PackedStringArray, arg_types : Array[String], is_self : bool) -> Dictionary :
	var safe : String = Linker.sanitize_ident(ln);
	var argc : int = args_arr.size();
	var args_str : String = ", ".join(args_arr);
	if (recv_type.begins_with("static:")) :
		var qn : String = recv_type.substr(7);
		var cur : Dictionary = _link.by_qname.get(qn, {});
		if (cur.is_empty() || cur.is_stub) : return {};
		if (cur.static_methods.has(ln)) :
			var mid : int = cur.static_methods[ln];
			var minfo : Dictionary = cur.abc.methods[mid];
			if ((minfo.flags & 0x05) == 0 && argc <= minfo.parameters.size()) :
				var pre : String = "" if is_self else ("if !%s._cinit_done: %s._ensure_cinit()" % [recv_expr, recv_expr]);
				var pfx : String = "" if is_self else (recv_expr + ".");
				var call_s : String = "%sm_%s(%s)" % [pfx, safe, args_str];
				var rt : String = _normalize_type(cur.abc.qualified_name(minfo.return_type));
				return {"pre": pre, "expr": call_s, "stmt": call_s, "type": rt};
		return {};

	var cur_qn : String = recv_type;
	var gd_guard : String = "";
	var guard : int = 0;
	while _link.by_qname.has(cur_qn) && !_link.by_qname[cur_qn].is_stub && guard < 16 :
		var cur : Dictionary = _link.by_qname[cur_qn];
		if (gd_guard.is_empty()) : gd_guard = "As3Object";
		if (cur.inst_methods.has(ln)) :
			var mid : int = cur.inst_methods[ln];
			var minfo : Dictionary = cur.abc.methods[mid];
			if ((minfo.flags & 0x05) == 0 && argc <= minfo.parameters.size()) :
				var rt : String = _normalize_type(cur.abc.qualified_name(minfo.return_type));
				if (is_self) :
					var cs : String = "m_%s(%s)" % [safe, args_str];
					return {"pre": "", "expr": cs, "stmt": cs, "type": rt};
				var ex : String = "(%s.m_%s(%s) if %s is %s else %s)" % [recv_expr, safe, args_str, recv_expr, gd_guard, _null_fallback(rt)];
				var st : String = "if %s is %s: %s.m_%s(%s)" % [recv_expr, gd_guard, recv_expr, safe, args_str];
				return {"pre": "", "expr": ex, "stmt": st, "type": rt};
			return {};
		if (cur.inst_slots.has(ln) || cur.inst_getters.has(ln)) :
			return {}; # Could be a Callable stored in a slot
		cur_qn = cur.super_qname;
		guard += 1;

	var b_qn : String = cur_qn;
	guard = 0;
	while BUILTIN_TRAITS.has(b_qn) && guard < 16 :
		var bt : Dictionary = BUILTIN_TRAITS[b_qn];
		var bgd : String = gd_guard if !gd_guard.is_empty() else bt.gd;
		if (bt.methods.has(ln)) :
			var minfo : Dictionary = bt.methods[ln];
			if (argc <= minfo.argc) :
				var cargs := PackedStringArray();
				var params : Array = minfo.params;
				for k : int in range(argc) :
					var pt : String = params[k] if k < params.size() else "*";
					cargs.append(_coerce_builtin_arg(args_arr[k], arg_types[k], pt));
				var cstr : String = ", ".join(cargs);
				var rt : String = _normalize_type(minfo.ret);
				if (is_self) :
					var cs : String = "m_%s(%s)" % [safe, cstr];
					return {"pre": "", "expr": cs, "stmt": cs, "type": rt};
				var ex : String = "(%s.m_%s(%s) if %s is %s else %s)" % [recv_expr, safe, cstr, recv_expr, bgd, _null_fallback(rt)];
				var st : String = "if %s is %s: %s.m_%s(%s)" % [recv_expr, bgd, recv_expr, safe, cstr];
				return {"pre": "", "expr": ex, "stmt": st, "type": rt};
			return {};
		b_qn = bt.get("super", "");
		guard += 1;
	var if_traits : Dictionary = _link.get("iface_traits", {});
	if (if_traits.has(recv_type)) :
		var q : Array[String] = [recv_type];
		var seen : Dictionary = {};
		while !q.is_empty() :
			var iqn : String = q.pop_front();
			if (seen.has(iqn) || !if_traits.has(iqn)) : continue;
			seen[iqn] = true;
			var it : Dictionary = if_traits[iqn];
			if (it.methods.has(ln)) :
				var mid : int = it.methods[ln];
				var minfo : Dictionary = it.abc.methods[mid];
				if ((minfo.flags & 0x05) == 0 && argc <= minfo.parameters.size()) :
					var rt : String = _normalize_type(it.abc.qualified_name(minfo.return_type));
					var ex : String = "(%s.m_%s(%s) if %s is As3Object else %s)" % [recv_expr, safe, args_str, recv_expr, _null_fallback(rt)];
					var st : String = "if %s is As3Object: %s.m_%s(%s)" % [recv_expr, recv_expr, safe, args_str];
					return {"pre": "", "expr": ex, "stmt": st, "type": rt};
				return {};
			for sqn : String in it.supers :
				q.append(sqn);
	return {};

static func _null_fallback(type_name : String) -> String :
	match type_name :
		"int", "uint": return "0";
		"Number": return "NAN";
		"Boolean": return "false";
		"String": return "\"\"";
		_: return "As3Rt.UNDEFINED";

static func _is_void_type(type_name : String) -> bool :
	return type_name.is_empty() || type_name == "void";

static func _default_ret_expr(type_name : String) -> String :
	if (_is_void_type(type_name)) :
		return "";
	match type_name :
		"int", "uint": return "0";
		"Number": return "NAN";
		"Boolean": return "false";
		_: return "null";

static func _coerce_slot_write(val_expr : String, val_type : String, slot_type : String) -> String :
	match slot_type :
		"int": return val_expr if val_type == "int" else ("As3Rt.i32(%s)" % val_expr);
		"uint": return val_expr if val_type == "uint" else ("As3Rt.u32(%s)" % val_expr);
		"Number": return val_expr if _is_num_type(val_type) else ("As3Rt.num(%s)" % val_expr);
		"Boolean": return val_expr if val_type == "Boolean" else ("As3Rt.truthy(%s)" % val_expr);
		"String": return val_expr if val_type == "String" else ("As3Rt.coerce_s(%s)" % val_expr);
		_: return val_expr;

static func _coerce_builtin_arg(val_expr : String, val_type : String, param_type : String) -> String :
	match param_type :
		"Number": return val_expr if _is_num_type(val_type) else ("As3Rt.num(%s)" % val_expr);
		"int": return val_expr if val_type == "int" else ("As3Rt.i32(%s)" % val_expr);
		"Boolean": return val_expr if val_type == "Boolean" else ("As3Rt.truthy(%s)" % val_expr);
		"String": return val_expr if val_type == "String" else ("As3Rt.to_str(%s)" % val_expr);
		_: return val_expr;

func _find_static_owner(desc : Dictionary, ln : String) -> String :
	var cur : Dictionary = desc;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (cur.static_slots.has(ln) || cur.static_methods.has(ln) || cur.static_getters.has(ln)) :
			return cur.qname;
		cur = _link.by_qname.get(cur.super_qname, {});
		guard += 1;
	return "";

func _is_member_of_self(desc : Dictionary, ln : String, is_static : bool) -> bool :
	if (is_static) :
		return desc.static_slots.has(ln) || desc.static_methods.has(ln) || desc.static_getters.has(ln);
	var cur : Dictionary = desc;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (cur.inst_slots.has(ln) || cur.inst_methods.has(ln) || cur.inst_getters.has(ln)) :
			return true;
		cur = _link.by_qname.get(cur.super_qname, {});
		guard += 1;
	return ln in ["addChild", "removeChild", "addEventListener", "removeEventListener", "addFrameScript", "stage", "graphics", "x", "y"];

func _self_get_expr(desc : Dictionary, ln : String, is_static : bool) -> String :
	var safe : String = Linker.sanitize_ident(ln);
	if (is_static) :
		if (desc.static_getters.has(ln)) : return "_g_%s()" % safe;
		if (desc.static_slots.has(ln)) : return "f_%s" % safe;
		return "As3Rt.bind_method(self, &\"m_%s\")" % safe;
	var cur : Dictionary = desc;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (cur.inst_getters.has(ln)) :
			return "_g_%s()" % safe;
		if (cur.inst_slots.has(ln)) :
			return "f_%s" % safe;
		if (cur.inst_methods.has(ln)) :
			return "As3Rt.bind_method(self, &\"m_%s\")" % safe;
		cur = _link.by_qname.get(cur.super_qname, {});
		guard += 1;
	return "As3Rt.getp(self, %s)" % _quote_str(ln);

func _self_set_stmt(desc : Dictionary, ln : String, val_expr : String, is_static : bool) -> String :
	var safe : String = Linker.sanitize_ident(ln);
	if (is_static) :
		if (desc.static_setters.has(ln)) : return "_s_%s(%s)" % [safe, val_expr];
		if (desc.static_slots.has(ln)) : return "f_%s = %s" % [safe, val_expr];
		return "";
	var cur : Dictionary = desc;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (cur.inst_setters.has(ln)) :
			return "_s_%s(%s)" % [safe, val_expr];
		if (cur.inst_slots.has(ln)) :
			return "f_%s = %s" % [safe, val_expr];
		cur = _link.by_qname.get(cur.super_qname, {});
		guard += 1;
	return "";

func _self_direct_call_expr(desc : Dictionary, ln : String, args_str : String, argc : int, is_static : bool) -> String :
	var safe : String = Linker.sanitize_ident(ln);
	if (is_static) :
		if (desc.static_methods.has(ln)) :
			var mid : int = desc.static_methods[ln];
			var minfo : Dictionary = desc.abc.methods[mid];
			if ((minfo.flags & 0x05) == 0 && argc <= minfo.parameters.size()) :
				return "m_%s(%s)" % [safe, args_str];
		return "";
	var cur : Dictionary = desc;
	var guard : int = 0;
	while !cur.is_empty() && guard < 16 :
		if (cur.inst_methods.has(ln)) :
			var mid : int = cur.inst_methods[ln];
			var minfo : Dictionary = cur.abc.methods[mid];
			if ((minfo.flags & 0x05) == 0 && argc <= minfo.parameters.size()) :
				return "m_%s(%s)" % [safe, args_str];
			return "";
		if (cur.inst_slots.has(ln) || cur.inst_getters.has(ln)) :
			return ""; # Could be a Callable stored in a slot
		cur = _link.by_qname.get(cur.super_qname, {});
		guard += 1;
	return "";

func _is_late_name(abc : Abc, index : int) -> bool :
	return index > 0 && index < abc.names.size() && abc.names[index].kind in [27, 28];

func _body_uses_scope(ops : Array) -> bool :
	for inst : Dictionary in ops :
		if (inst.op == 0x65) : # getscopeobject
			return true;
	return false;

func _compute_block_stack_depths(abc : Abc, ops : Array, blocks : Array) -> void :
	blocks[0].entry_sp = 0;
	var queue : Array[int] = [0];
	while !queue.is_empty() :
		var bid : int = queue.pop_front();
		var b : Dictionary = blocks[bid];
		var sp : int = b.entry_sp;
		var fallthrough : bool = true;
		for i : int in range(b.start, b.end) :
			var inst : Dictionary = ops[i];
			var op : int = inst.op;
			sp = maxi(0, sp + _stack_delta(abc, inst));
			if (op == 0x10) :
				_propagate_sp(blocks, inst.target_block, sp, queue);
				fallthrough = false;
			elif (op in Ir.BRANCH_OPS) :
				_propagate_sp(blocks, inst.target_block, sp, queue);
			elif (op == 0x1b) :
				_propagate_sp(blocks, inst.default_block, sp, queue);
				for cb : int in inst.case_blocks :
					_propagate_sp(blocks, cb, sp, queue);
				fallthrough = false;
			elif (op == 0x47 || op == 0x48 || op == 0x03) :
				fallthrough = false;
		if (fallthrough && bid + 1 < blocks.size()) :
			_propagate_sp(blocks, bid + 1, sp, queue);

func _propagate_sp(blocks : Array, target : int, sp : int, queue : Array[int]) -> void :
	if (target < 0 || target >= blocks.size()) :
		return;
	if (blocks[target].entry_sp < 0) :
		blocks[target].entry_sp = sp;
		queue.append(target);

func _compute_block_stack_types(abc : Abc, ops : Array, blocks : Array, local_types : Array[String]) -> void :
	blocks[0]["entry_stack_types"] = {};
	var queue : Array[int] = [0];
	var iterations : int = 0;
	var max_iter : int = blocks.size() * 8 + 32;
	while !queue.is_empty() && iterations < max_iter :
		iterations += 1;
		var bid : int = queue.pop_front();
		var b : Dictionary = blocks[bid];
		var sp : int = maxi(0, b.entry_sp);
		var st : Dictionary = b.get("entry_stack_types", {}).duplicate();
		var fallthrough : bool = true;
		for i : int in range(b.start, b.end) :
			var inst : Dictionary = ops[i];
			var op : int = inst.op;
			var prev_sp : int = sp;
			var delta : int = _stack_delta(abc, inst);
			sp = maxi(0, sp + delta);
			var pushed_at : int = -1;
			var pushed_t : String = "";
			match op :
				0x20: pushed_at = prev_sp; pushed_t = "null";
				0x24, 0x25, 0x2d: pushed_at = prev_sp; pushed_t = "int";
				0x2e: pushed_at = prev_sp; pushed_t = "uint";
				0x28, 0x2f: pushed_at = prev_sp; pushed_t = "Number";
				0x26, 0x27: pushed_at = prev_sp; pushed_t = "Boolean";
				0x2c: pushed_at = prev_sp; pushed_t = "String";
				0x2a: # dup
					if (prev_sp > 0 && st.has(prev_sp - 1)) :
						pushed_at = prev_sp; pushed_t = st[prev_sp - 1];
				0x2b: # swap
					if (prev_sp >= 2) :
						var ta : String = st.get(prev_sp - 1, "");
						var tb : String = st.get(prev_sp - 2, "");
						if (ta.is_empty()) : st.erase(prev_sp - 2);
						else : st[prev_sp - 2] = ta;
						if (tb.is_empty()) : st.erase(prev_sp - 1);
						else : st[prev_sp - 1] = tb;
				0x62, 0xd0, 0xd1, 0xd2, 0xd3: # getlocal*
					var li : int = inst.a if op == 0x62 else op - 0xd0;
					if (li < local_types.size() && !local_types[li].is_empty()) :
						pushed_at = prev_sp; pushed_t = local_types[li];
				0x70, 0x85: pushed_at = maxi(0, sp - 1); pushed_t = "String";
				0x73, 0x83, 0xc0, 0xc1, 0xc4, 0xc5, 0xc6, 0xc7, 0x97, 0xa5, 0xa6, 0xa8, 0xa9, 0xaa:
					pushed_at = maxi(0, sp - 1); pushed_t = "int";
				0x74, 0x88, 0xa7: pushed_at = maxi(0, sp - 1); pushed_t = "uint";
				0x75, 0x84, 0x90, 0x91, 0x93, 0xa1, 0xa2, 0xa3, 0xa4:
					pushed_at = maxi(0, sp - 1); pushed_t = "Number";
				0x76, 0x81, 0x96, 0xab, 0xac, 0xad, 0xae, 0xaf, 0xb0, 0xb2, 0xb3, 0xb4:
					pushed_at = maxi(0, sp - 1); pushed_t = "Boolean";
				0x80, 0x86: # coerce / astype
					var tn : String = _normalize_type(abc.qualified_name(inst.a));
					if (!tn.is_empty()) : pushed_at = maxi(0, sp - 1); pushed_t = tn;
				0x82: # coerce_a (preserves existing stack type)
					if (st.has(maxi(0, sp - 1))) :
						pushed_at = maxi(0, sp - 1); pushed_t = st[maxi(0, sp - 1)];
				0x56: pushed_at = maxi(0, sp - 1); pushed_t = "Array";
				0x4a: # constructprop
					var qn : String = _normalize_type(abc.qualified_name(inst.a));
					if (!qn.is_empty()) : pushed_at = maxi(0, sp - 1); pushed_t = qn;
			if (op != 0x2b) :
				var top_mod : int = mini(prev_sp, sp);
				if (sp <= prev_sp && !(op in [0x02, 0x08, 0x09, 0x1d, 0x29, 0x30, 0x63, 0x92, 0x94, 0xc2, 0xc3, 0xd4, 0xd5, 0xd6, 0xd7])) :
					top_mod = maxi(0, sp - 1);
				for sk : int in st.keys() :
					if (sk >= top_mod) :
						st.erase(sk);
				if (pushed_at >= 0 && !pushed_t.is_empty()) :
					st[pushed_at] = pushed_t;
			if (op == 0x10) :
				_propagate_st(blocks, inst.target_block, sp, st, queue);
				fallthrough = false;
			elif (op in Ir.BRANCH_OPS) :
				_propagate_st(blocks, inst.target_block, sp, st, queue);
			elif (op == 0x1b) :
				_propagate_st(blocks, inst.default_block, sp, st, queue);
				for cb : int in inst.case_blocks :
					_propagate_st(blocks, cb, sp, st, queue);
				fallthrough = false;
			elif (op == 0x47 || op == 0x48 || op == 0x03) :
				fallthrough = false;
		if (fallthrough && bid + 1 < blocks.size()) :
			_propagate_st(blocks, bid + 1, sp, st, queue);

static func _propagate_st(blocks : Array, target : int, sp : int, st : Dictionary, queue : Array[int]) -> void :
	if (target < 0 || target >= blocks.size()) :
		return;
	var tb : Dictionary = blocks[target];
	if (!tb.has("entry_stack_types")) :
		var init_st : Dictionary = {};
		for sk : int in range(sp) :
			init_st[sk] = st.get(sk, "*");
		tb["entry_stack_types"] = init_st;
		queue.append(target);
		return;
	var cur : Dictionary = tb["entry_stack_types"];
	var changed : bool = false;
	for sk : int in range(sp) :
		var incoming : String = st.get(sk, "*");
		var existing : String = cur.get(sk, "*");
		var joined : String = _join_types(existing, incoming);
		if (joined != existing) :
			cur[sk] = joined;
			changed = true;
	if (changed) :
		queue.append(target);

func _stack_delta(abc : Abc, inst : Dictionary) -> int :
	var op : int = inst.op;
	match op :
		0x20, 0x21, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2a, 0x2c, 0x2d, 0x2e, 0x2f, \
		0x32, 0x40, 0x57, 0x5a, 0x5d, 0x5e, 0x60, 0x62, 0x64, 0x65, 0xd0, 0xd1, 0xd2, 0xd3:
			return 1;
		0x29, 0x30, 0x63, 0xd4, 0xd5, 0xd6, 0xd7, 0x11, 0x12, 0x1b, 0x48, 0x03, \
		0x23, 0x1e, 0x87, 0xb3, 0xb4, 0xa0, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, \
		0xab, 0xac, 0xad, 0xae, 0xaf, 0xb0, 0xc5, 0xc6, 0xc7:
			return -1;
		0x0c, 0x0d, 0x0e, 0x0f, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x6d:
			return -2;
		0x04, 0x66, 0x6a:
			return -1 if _is_late_name(abc, inst.a) else 0;
		0x05, 0x61, 0x68:
			return -3 if _is_late_name(abc, inst.a) else -2;
		0x56: return 1 - inst.a;
		0x55: return 1 - inst.a * 2;
		0x53: return -inst.a;
		0x45, 0x46, 0x4c: return -inst.b;
		0x4e, 0x4f: return -(inst.b + 1);
		0x41: return -(inst.a + 1);
		0x42: return -inst.a;
		0x4a: return -inst.b;
		0x49: return -(inst.a + 1);
	return 0;

static func _quote_str(s : String) -> String :
	return "\"%s\"" % s.c_escape();

static func _float_lit(v : float) -> String :
	if (is_nan(v)) : return "NAN";
	if (is_inf(v)) : return "-INF" if v < 0.0 else "INF";
	var s : String = str(v);
	if (!s.contains(".") && !s.contains("e") && !s.contains("E")) :
		s += ".0";
	return s;
