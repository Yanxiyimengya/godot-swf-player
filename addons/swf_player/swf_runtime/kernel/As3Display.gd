@tool
class_name As3Display extends RefCounted;

## Flash Event, DisplayObject hierarchy, BitmapData, TextField, Stage, Loader, Sound, URLLoader, SharedObject.

## flash.events.Event — mirrors Ruffle's core/src/avm2/events.rs.
class As3Event extends As3Object:
	const PHASE_CAPTURING : int = 1;
	const PHASE_AT_TARGET : int = 2;
	const PHASE_BUBBLING : int = 3;

	const PROP_ALLOW : int = 0;
	const PROP_STOP : int = 1;
	const PROP_STOP_IMMEDIATE : int = 2;

	var f_type : String = "";
	var f_bubbles : bool = false;
	var f_cancelable : bool = false;
	var f_target : Variant = null;
	var f_currentTarget : Variant = null;
	var f_eventPhase : int = PHASE_AT_TARGET;
	var _cancelled : bool = false;
	var _propagation : int = PROP_ALLOW;
	var f_text : String = "";
	var f_stageX : float = 0.0;
	var f_stageY : float = 0.0;
	var f_localX : float = 0.0;
	var f_localY : float = 0.0;
	var f_buttonDown : bool = false;
	var f_delta : int = 0;
	var f_keyCode : int = 0;
	var f_charCode : int = 0;
	var f_shiftKey : bool = false;
	var f_ctrlKey : bool = false;
	var f_altKey : bool = false;
	var f_bytesLoaded : float = 0.0;
	var f_bytesTotal : float = 0.0;

	func _init(type : String = "", bubbles : bool = false, cancelable : bool = false) -> void :
		f_type = type;
		f_bubbles = bubbles;
		f_cancelable = cancelable;

	func _as3_class_name() -> String :
		return "flash.events.Event";

	func m_stopPropagation() -> void :
		if (_propagation == PROP_ALLOW) :
			_propagation = PROP_STOP;

	func m_stopImmediatePropagation() -> void :
		_propagation = PROP_STOP_IMMEDIATE;

	func m_preventDefault() -> void :
		if (f_cancelable) :
			_cancelled = true;

	func m_isDefaultPrevented() -> bool :
		return _cancelled;

	func m_clone() -> As3Event :
		var copy := As3Event.new(f_type, f_bubbles, f_cancelable);
		copy.f_text = f_text;
		copy.f_stageX = f_stageX; copy.f_stageY = f_stageY;
		copy.f_localX = f_localX; copy.f_localY = f_localY;
		copy.f_buttonDown = f_buttonDown; copy.f_delta = f_delta;
		copy.f_keyCode = f_keyCode; copy.f_charCode = f_charCode;
		copy.f_shiftKey = f_shiftKey; copy.f_ctrlKey = f_ctrlKey; copy.f_altKey = f_altKey;
		copy.f_bytesLoaded = f_bytesLoaded; copy.f_bytesTotal = f_bytesTotal;
		return copy;

	func _as3_get(key : Variant) -> Variant :
		match key :
			"type": return f_type;
			"bubbles": return f_bubbles;
			"cancelable": return f_cancelable;
			"target": return f_target;
			"currentTarget": return f_currentTarget;
			"eventPhase": return f_eventPhase;
			"text": return f_text;
			"stageX": return f_stageX;
			"stageY": return f_stageY;
			"localX": return f_localX;
			"localY": return f_localY;
			"buttonDown": return f_buttonDown;
			"delta": return f_delta;
			"keyCode": return f_keyCode;
			"charCode": return f_charCode;
			"shiftKey": return f_shiftKey;
			"ctrlKey": return f_ctrlKey;
			"altKey": return f_altKey;
			"bytesLoaded": return f_bytesLoaded;
			"bytesTotal": return f_bytesTotal;
		return super._as3_get(key);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"stopPropagation": m_stopPropagation(); return null;
			"stopImmediatePropagation": m_stopImmediatePropagation(); return null;
			"preventDefault": m_preventDefault(); return null;
			"isDefaultPrevented": return m_isDefaultPrevented();
			"clone": return m_clone();
			"updateAfterEvent": return null;
			"toString": return "[Event type=\"%s\" bubbles=%s cancelable=%s eventPhase=%d]" % [f_type, str(f_bubbles), str(f_cancelable), f_eventPhase];
		return super._as3_call(method_name, args);


## flash.events.EventDispatcher — mirrors Ruffle's 3-phase capture/target/bubble dispatch & priority lists.
class As3EventDispatcher extends As3Object:
	var domain : Variant;
	var _listeners : Dictionary = {}; # event_type -> Array[Dictionary{cb, key, priority}] (target/bubble)
	var _capture_listeners : Dictionary = {}; # event_type -> Array[Dictionary{cb, key, priority}] (capture)
	var _event_target : Variant = null;

	func _init(dom : Variant = null, target : Variant = null) -> void :
		domain = dom;
		_event_target = target;

	func _as3_class_name() -> String :
		return "flash.events.EventDispatcher";

	func m_addEventListener(type : String, listener : Variant, use_capture : bool = false, priority : int = 0, weak : bool = false) -> void :
		if (!(listener is Callable)) :
			return;
		var table : Dictionary = _capture_listeners if use_capture else _listeners;
		var key : Callable = As3Rt.weak_method(listener);
		var list : Array = table.get(type, []);
		for entry : Dictionary in list :
			if (entry.key == key) :
				return;
		var target : Object = key.get_object();
		if (!weak && target is As3Object && !key.is_custom()) :
			listener = As3Rt.bind_method(target, key.get_method());
		var stored_cb : Callable = key if weak else listener;
		var rec : Dictionary = {"cb": stored_cb, "key": key, "priority": priority};
		# Insert descending by priority, preserving insertion order for equal priorities.
		var inserted : bool = false;
		for idx : int in range(list.size()) :
			if (priority > int(list[idx].priority)) :
				list.insert(idx, rec);
				inserted = true;
				break;
		if (!inserted) :
			list.append(rec);
		if (!weak) :
			_gc_write(stored_cb);
		table[type] = list;
		if (domain != null && (type == "enterFrame" || type == "exitFrame")) :
			domain.register_frame_target(self);

	func m_removeEventListener(type : String, listener : Variant, use_capture : bool = false) -> void :
		var table : Dictionary = _capture_listeners if use_capture else _listeners;
		if (!(listener is Callable) || !table.has(type)) :
			return;
		var list : Array = table[type];
		var key : Callable = As3Rt.weak_method(listener);
		for index : int in range(list.size() - 1, -1, -1) :
			if (list[index].key == key) :
				list.remove_at(index);
		if (domain != null && !m_hasEventListener("enterFrame") && !m_hasEventListener("exitFrame")) :
			domain.unregister_frame_target(self);

	func m_hasEventListener(type : String) -> bool :
		for entry : Dictionary in _listeners.get(type, []) :
			if ((entry.cb as Callable).is_valid()) :
				return true;
		for entry : Dictionary in _capture_listeners.get(type, []) :
			if ((entry.cb as Callable).is_valid()) :
				return true;
		return false;

	func m_willTrigger(type : String) -> bool :
		if (m_hasEventListener(type)) :
			return true;
		if (self is As3DisplayObject) :
			var cur : Variant = (self as As3DisplayObject)._g_parent();
			var depth : int = 0;
			while cur is As3DisplayObject && depth < 128 :
				if ((cur as As3DisplayObject).m_hasEventListener(type)) :
					return true;
				cur = (cur as As3DisplayObject)._g_parent();
				depth += 1;
		return false;

	func m_dispatchEvent(event : Variant) -> bool :
		if (!(event is As3Event)) :
			return false;
		var ev : As3Event = event;
		# Re-dispatching an already-dispatched event clones it per Flash/Ruffle spec.
		if (ev.f_target != null) :
			ev = ev.m_clone();
		ev.f_target = _event_target if _event_target != null else self;
		ev._gc_write(ev.f_target);
		ev._propagation = As3Event.PROP_ALLOW;
		ev._cancelled = false;
		# Build ancestor chain [root, ..., parent] for DisplayObject targets.
		var ancestors : Array[As3EventDispatcher] = [];
		if (self is As3DisplayObject) :
			var cur : Variant = (self as As3DisplayObject)._g_parent();
			var depth : int = 0;
			while cur is As3DisplayObject && depth < 128 :
				ancestors.append(cur);
				cur = (cur as As3DisplayObject)._g_parent();
				depth += 1;
			if (domain != null && domain.stage != null && self != domain.stage && domain.is_on_stage(self as As3DisplayObject)) :
				if (ancestors.is_empty() || ancestors[ancestors.size() - 1] != domain.stage) :
					ancestors.append(domain.stage);
			ancestors.reverse();
		# 1. Capture phase (top-down)
		ev.f_eventPhase = As3Event.PHASE_CAPTURING;
		for anc : As3EventDispatcher in ancestors :
			if (ev._propagation != As3Event.PROP_ALLOW) :
				break;
			ev.f_currentTarget = anc;
			ev._gc_write(anc);
			anc._dispatch_phase(ev, true);
		# 2. Target phase
		if (ev._propagation == As3Event.PROP_ALLOW) :
			ev.f_eventPhase = As3Event.PHASE_AT_TARGET;
			ev.f_currentTarget = self;
			ev._gc_write(self);
			_dispatch_phase(ev, false);
		# 3. Bubble phase (bottom-up if bubbles)
		if (ev.f_bubbles && ev._propagation == As3Event.PROP_ALLOW) :
			ev.f_eventPhase = As3Event.PHASE_BUBBLING;
			for i : int in range(ancestors.size() - 1, -1, -1) :
				if (ev._propagation != As3Event.PROP_ALLOW) :
					break;
				var anc : As3EventDispatcher = ancestors[i];
				ev.f_currentTarget = anc;
				ev._gc_write(anc);
				anc._dispatch_phase(ev, false);
		return !ev._cancelled;

	func dispatch_local(ev : As3Event) -> void :
		_dispatch_phase(ev, false);

	func _dispatch_phase(ev : As3Event, use_capture : bool) -> void :
		var table : Dictionary = _capture_listeners if use_capture else _listeners;
		if (!table.has(ev.f_type)) :
			return;
		var registered : Array = table[ev.f_type];
		var snapshot : Array = registered.duplicate();
		for entry : Dictionary in snapshot :
			if (ev._propagation == As3Event.PROP_STOP_IMMEDIATE) :
				break;
			var cb : Callable = entry.cb;
			if (!cb.is_valid()) :
				registered.erase(entry);
				continue;
			if (cb.get_argument_count() == 0) :
				cb.call();
			else :
				cb.call(ev);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"addEventListener":
				profile_calls += 1;
				m_addEventListener(As3Rt.to_str(args[0]), args[1],
					As3Rt.truthy(args[2]) if args.size() > 2 else false,
					As3Rt.i32(args[3]) if args.size() > 3 else 0,
					As3Rt.truthy(args[4]) if args.size() > 4 else false);
				return null;
			"removeEventListener":
				profile_calls += 1;
				m_removeEventListener(As3Rt.to_str(args[0]), args[1],
					As3Rt.truthy(args[2]) if args.size() > 2 else false);
				return null;
			"hasEventListener":
				profile_calls += 1;
				return m_hasEventListener(As3Rt.to_str(args[0]));
			"willTrigger":
				profile_calls += 1;
				return m_willTrigger(As3Rt.to_str(args[0]));
			"dispatchEvent":
				profile_calls += 1;
				return m_dispatchEvent(args[0]);
		return super._as3_call(method_name, args);


## flash.utils.Timer — mirrors Ruffle's flash/utils/timer.rs & core/src/timer.rs.
class As3Timer extends As3EventDispatcher:
	var f_delay : float = 0.0;
	var f_repeatCount : int = 0;
	var f_currentCount : int = 0;
	var f_running : bool = false;
	var _timer_id : int = -1;

	func _init(dom : Variant = null, delay_ms : float = 0.0, repeat : int = 0) -> void :
		super._init(dom, self);
		f_delay = maxf(0.0, delay_ms);
		f_repeatCount = maxi(0, repeat);

	func _as3_class_name() -> String :
		return "flash.utils.Timer";

	func m_start() -> void :
		if (f_running) :
			return;
		if (f_repeatCount > 0 && f_currentCount >= f_repeatCount) :
			return;
		f_running = true;
		if (domain != null && domain.has_method("register_timer")) :
			_timer_id = domain.register_timer(f_delay, false, _on_tick);

	func m_stop() -> void :
		if (!f_running) :
			return;
		f_running = false;
		if (_timer_id >= 0 && domain != null && domain.has_method("cancel_timer")) :
			domain.cancel_timer(_timer_id);
		_timer_id = -1;

	func m_reset() -> void :
		m_stop();
		f_currentCount = 0;

	func _on_tick() -> void :
		if (!f_running) :
			return;
		f_currentCount += 1;
		m_dispatchEvent(As3Event.new("timer", false, false));
		if (f_repeatCount > 0 && f_currentCount >= f_repeatCount) :
			m_stop();
			m_dispatchEvent(As3Event.new("timerComplete", false, false));

	func _as3_get(key : Variant) -> Variant :
		match key :
			"delay": return f_delay;
			"repeatCount": return f_repeatCount;
			"currentCount": return f_currentCount;
			"running": return f_running;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"delay":
				f_delay = maxf(0.0, As3Rt.num(val));
				if (f_running) :
					m_stop();
					m_start();
				return;
			"repeatCount":
				f_repeatCount = maxi(0, As3Rt.i32(val));
				if (f_repeatCount > 0 && f_currentCount >= f_repeatCount) :
					m_stop();
				return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"start": m_start(); return null;
			"stop": m_stop(); return null;
			"reset": m_reset(); return null;
		return super._as3_call(method_name, args);


## flash.display.Graphics — mirrors Ruffle's core/src/drawing.rs & flash/display/graphics.rs.
class As3Graphics extends As3Object:
	var owner : As3DisplayObject;
	var _has_fill : bool = false;
	var _fill_style : Dictionary = {};
	var _has_line : bool = false;
	var _line_style : Dictionary = {};
	var _cursor : Vector2 = Vector2.ZERO;
	var _fill_start : Vector2 = Vector2.ZERO;
	var _current_fill_poly : PackedVector2Array = PackedVector2Array();
	var _current_line_poly : PackedVector2Array = PackedVector2Array();
	var _paths : Array[Dictionary] = [];
	var _dirty : bool = false;
	var _cached_batches : Array[Dictionary] = [];
	var _cached_bounds : Rect2 = Rect2();
	var _revision : int = 0;

	func _init(own : As3DisplayObject) -> void :
		owner = own;

	func _as3_class_name() -> String :
		return "flash.display.Graphics";

	func _touch() -> void :
		_dirty = true;
		_revision += 1;
		if (owner != null) :
			owner._mark_dirty();

	func _flush_fill_subpath() -> void :
		if (_has_fill && _current_fill_poly.size() >= 3) :
			_paths.append({"kind": "fill", "style": _fill_style.duplicate(true), "points": _current_fill_poly.duplicate()});
		_current_fill_poly = PackedVector2Array();

	func _flush_line_subpath() -> void :
		if (_has_line && _current_line_poly.size() >= 2) :
			_paths.append({"kind": "line", "style": _line_style.duplicate(true), "points": _current_line_poly.duplicate()});
		_current_line_poly = PackedVector2Array();

	func m_clear() -> void :
		_has_fill = false;
		_fill_style.clear();
		_has_line = false;
		_line_style.clear();
		_cursor = Vector2.ZERO;
		_fill_start = Vector2.ZERO;
		_current_fill_poly = PackedVector2Array();
		_current_line_poly = PackedVector2Array();
		_paths.clear();
		_cached_batches.clear();
		_cached_bounds = Rect2();
		if (owner != null) :
			owner._rectangles.clear();
		_touch();

	func m_beginFill(color : int, alpha : float = 1.0) -> void :
		_flush_fill_subpath();
		var rgb : int = color & 0xffffff;
		var col : Color = Color.hex((rgb << 8) | roundi(clampf(alpha, 0.0, 1.0) * 255.0));
		_fill_style = {"type": 0, "color": col};
		_has_fill = true;
		_fill_start = _cursor;
		_current_fill_poly = PackedVector2Array([_cursor]);

	func m_beginGradientFill(type : String, colors : Variant, alphas : Variant, ratios : Variant,
			matrix : Variant = null, spread : String = "pad", interp : String = "rgb", focal : float = 0.0) -> void :
		_flush_fill_subpath();
		var cols_f : PackedFloat32Array = As3Geom._array_to_floats(colors);
		var alps_f : PackedFloat32Array = As3Geom._array_to_floats(alphas);
		var rats_f : PackedFloat32Array = As3Geom._array_to_floats(ratios);
		var count : int = mini(cols_f.size(), mini(alps_f.size(), rats_f.size()));
		var stops : Array = [];
		for i : int in range(count) :
			var c : Color = As3Geom._filter_color(int(cols_f[i]), alps_f[i]);
			stops.append({"ratio": clampf(rats_f[i] / 255.0, 0.0, 1.0), "color": c});
		if (stops.is_empty()) :
			stops.append({"ratio": 0.0, "color": Color.TRANSPARENT});
		var fill_type : int = 16;
		if (type == "radial") :
			fill_type = 19 if absf(focal) > 0.0001 else 18;
		var mat : Transform2D = (matrix as As3Geom.As3Matrix).to_transform2d() if matrix is As3Geom.As3Matrix else Transform2D.IDENTITY;
		var spread_i : int = 0 if spread == "pad" else (1 if spread == "reflect" else 2);
		var interp_i : int = 1 if interp == "linearRGB" else 0;
		_fill_style = {"type": fill_type, "matrix": mat, "stops": stops,
			"spread": spread_i, "interpolation": interp_i, "focal": clampf(focal, -0.99, 0.99)};
		_has_fill = true;
		_fill_start = _cursor;
		_current_fill_poly = PackedVector2Array([_cursor]);

	func m_beginBitmapFill(bitmap : Variant, matrix : Variant = null, repeat : bool = true, smooth : bool = false) -> void :
		_flush_fill_subpath();
		if (bitmap is As3BitmapData && bitmap.surface != null && !bitmap.surface.disposed) :
			var tex : Texture2D = bitmap.backend.get_texture(bitmap.surface);
			if (tex != null) :
				var mat : Transform2D = (matrix as As3Geom.As3Matrix).to_transform2d() if matrix is As3Geom.As3Matrix else Transform2D.IDENTITY;
				var ftype : int = (64 if smooth else 66) if repeat else (65 if smooth else 67);
				_fill_style = {"type": ftype, "texture": tex, "matrix": mat,
					"premultiplied": bitmap.surface.transparent && tex is ViewportTexture};
				_has_fill = true;
				_fill_start = _cursor;
				_current_fill_poly = PackedVector2Array([_cursor]);

	func m_endFill() -> void :
		_flush_fill_subpath();
		_has_fill = false;
		_fill_style.clear();
		_touch();

	func m_lineStyle(thickness : Variant = NAN, color : int = 0, alpha : float = 1.0,
			_pixel_hinting : bool = false, _scale_mode : String = "normal",
			caps : Variant = null, joints : Variant = null, miter : float = 3.0) -> void :
		_flush_line_subpath();
		var th : float = As3Rt.num(thickness);
		if (is_nan(th) || thickness == null) :
			_has_line = false;
			_line_style.clear();
			return;
		var col : Color = As3Geom._filter_color(color, alpha);
		_line_style = {"width": maxf(1.0, th), "color": col,
			"caps": As3Rt.to_str(caps) if caps != null else "round",
			"joints": As3Rt.to_str(joints) if joints != null else "round",
			"miter": miter};
		_has_line = true;
		_current_line_poly = PackedVector2Array([_cursor]);

	func m_moveTo(x : float, y : float) -> void :
		_flush_fill_subpath();
		_flush_line_subpath();
		_cursor = Vector2(x, y);
		_fill_start = _cursor;
		if (_has_fill) :
			_current_fill_poly = PackedVector2Array([_cursor]);
		if (_has_line) :
			_current_line_poly = PackedVector2Array([_cursor]);

	func m_lineTo(x : float, y : float) -> void :
		var target := Vector2(x, y);
		if (_has_fill) :
			if (_current_fill_poly.is_empty()) :
				_current_fill_poly.append(_cursor);
			_current_fill_poly.append(target);
		if (_has_line) :
			if (_current_line_poly.is_empty()) :
				_current_line_poly.append(_cursor);
			_current_line_poly.append(target);
		_cursor = target;
		_touch();

	func m_curveTo(cx : float, cy : float, ax : float, ay : float) -> void :
		var p0 : Vector2 = _cursor;
		var p1 := Vector2(cx, cy);
		var p2 := Vector2(ax, ay);
		var chord : float = p0.distance_to(p1) + p1.distance_to(p2);
		var steps : int = clampi(int(ceilf(chord / 6.0)), 4, 32);
		for i : int in range(1, steps + 1) :
			var t : float = float(i) / float(steps);
			var mt : float = 1.0 - t;
			var pt : Vector2 = mt * mt * p0 + 2.0 * mt * t * p1 + t * t * p2;
			m_lineTo(pt.x, pt.y);

	func m_cubicCurveTo(c1x : float, c1y : float, c2x : float, c2y : float, ax : float, ay : float) -> void :
		var p0 : Vector2 = _cursor;
		var p1 := Vector2(c1x, c1y);
		var p2 := Vector2(c2x, c2y);
		var p3 := Vector2(ax, ay);
		var chord : float = p0.distance_to(p1) + p1.distance_to(p2) + p2.distance_to(p3);
		var steps : int = clampi(int(ceilf(chord / 6.0)), 6, 40);
		for i : int in range(1, steps + 1) :
			var t : float = float(i) / float(steps);
			var mt : float = 1.0 - t;
			var pt : Vector2 = mt * mt * mt * p0 + 3.0 * mt * mt * t * p1 + 3.0 * mt * t * t * p2 + t * t * t * p3;
			m_lineTo(pt.x, pt.y);

	func m_drawRect(x : float, y : float, w : float, h : float) -> void :
		if (w == 0.0 || h == 0.0) :
			return;
		m_moveTo(x, y);
		m_lineTo(x + w, y);
		m_lineTo(x + w, y + h);
		m_lineTo(x, y + h);
		m_lineTo(x, y);
		_flush_fill_subpath();
		_flush_line_subpath();
		_touch();

	func m_drawRoundRect(x : float, y : float, w : float, h : float, ew : float, eh : Variant = NAN) -> void :
		var eh_f : float = ew if (eh == null || is_nan(As3Rt.num(eh))) else As3Rt.num(eh);
		var rx : float = minf(absf(ew) * 0.5, absf(w) * 0.5);
		var ry : float = minf(absf(eh_f) * 0.5, absf(h) * 0.5);
		m_drawRoundRectComplex(x, y, w, h, rx, rx, rx, rx);

	func m_drawRoundRectComplex(x : float, y : float, w : float, h : float,
			tl : float, tr : float, bl : float, br : float) -> void :
		var max_r : float = minf(absf(w), absf(h)) * 0.5;
		tl = clampf(tl, 0.0, max_r); tr = clampf(tr, 0.0, max_r);
		bl = clampf(bl, 0.0, max_r); br = clampf(br, 0.0, max_r);
		m_moveTo(x + tl, y);
		m_lineTo(x + w - tr, y);
		if (tr > 0.0) : m_curveTo(x + w, y, x + w, y + tr);
		m_lineTo(x + w, y + h - br);
		if (br > 0.0) : m_curveTo(x + w, y + h, x + w - br, y + h);
		m_lineTo(x + bl, y + h);
		if (bl > 0.0) : m_curveTo(x, y + h, x, y + h - bl);
		m_lineTo(x, y + tl);
		if (tl > 0.0) : m_curveTo(x, y, x + tl, y);
		_flush_fill_subpath();
		_flush_line_subpath();
		_touch();

	func m_drawCircle(cx : float, cy : float, radius : float) -> void :
		m_drawEllipse(cx - radius, cy - radius, radius * 2.0, radius * 2.0);

	func m_drawEllipse(x : float, y : float, w : float, h : float) -> void :
		var rx : float = w * 0.5;
		var ry : float = h * 0.5;
		var cx : float = x + rx;
		var cy : float = y + ry;
		var steps : int = clampi(int(ceilf(TAU * maxf(absf(rx), absf(ry)) / 6.0)), 16, 72);
		m_moveTo(cx + rx, cy);
		for i : int in range(1, steps + 1) :
			var ang : float = TAU * float(i) / float(steps);
			m_lineTo(cx + cos(ang) * rx, cy + sin(ang) * ry);
		_flush_fill_subpath();
		_flush_line_subpath();
		_touch();

	func m_drawPath(commands : Variant, data : Variant, _winding : String = "evenOdd") -> void :
		var cmds : PackedFloat32Array = As3Geom._array_to_floats(commands);
		var pts : PackedFloat32Array = As3Geom._array_to_floats(data);
		var di : int = 0;
		for c_f : float in cmds :
			match int(c_f) :
				1: # MOVE_TO
					if (di + 1 < pts.size()) : m_moveTo(pts[di], pts[di + 1]); di += 2;
				2: # LINE_TO
					if (di + 1 < pts.size()) : m_lineTo(pts[di], pts[di + 1]); di += 2;
				3: # CURVE_TO
					if (di + 3 < pts.size()) : m_curveTo(pts[di], pts[di + 1], pts[di + 2], pts[di + 3]); di += 4;
				4: # WIDE_MOVE_TO
					if (di + 3 < pts.size()) : m_moveTo(pts[di + 2], pts[di + 3]); di += 4;
				5: # WIDE_LINE_TO
					if (di + 3 < pts.size()) : m_lineTo(pts[di + 2], pts[di + 3]); di += 4;
				6: # CUBIC_CURVE_TO
					if (di + 5 < pts.size()) : m_cubicCurveTo(pts[di], pts[di + 1], pts[di + 2], pts[di + 3], pts[di + 4], pts[di + 5]); di += 6;

	func m_copyFrom(source : Variant) -> void :
		if (!(source is As3Graphics)) :
			return;
		var s : As3Graphics = source;
		m_clear();
		for p : Dictionary in s._paths :
			_paths.append({"kind": p.kind, "style": p.style.duplicate(true), "points": (p.points as PackedVector2Array).duplicate()});
		if (s._has_fill && s._current_fill_poly.size() >= 3) :
			_paths.append({"kind": "fill", "style": s._fill_style.duplicate(true), "points": s._current_fill_poly.duplicate()});
		if (s._has_line && s._current_line_poly.size() >= 2) :
			_paths.append({"kind": "line", "style": s._line_style.duplicate(true), "points": s._current_line_poly.duplicate()});
		_touch();

	static func _build_stroke_triangles(pts : PackedVector2Array, width : float) -> PackedVector2Array :
		var out := PackedVector2Array();
		var half : float = width * 0.5;
		for i : int in range(pts.size() - 1) :
			var a : Vector2 = pts[i];
			var b : Vector2 = pts[i + 1];
			var d : Vector2 = b - a;
			var len_sq : float = d.length_squared();
			if (len_sq < 1e-8) : continue;
			var n : Vector2 = Vector2(-d.y, d.x) / sqrt(len_sq) * half;
			var v0 : Vector2 = a - n;
			var v1 : Vector2 = a + n;
			var v2 : Vector2 = b + n;
			var v3 : Vector2 = b - n;
			out.append(v0); out.append(v1); out.append(v2);
			out.append(v0); out.append(v2); out.append(v3);
		return out;

	func _rebuild_cache() -> void :
		if (!_dirty) :
			return;
		_dirty = false;
		_cached_batches.clear();
		var bounds := Rect2();
		var has_b : bool = false;
		var all_paths : Array[Dictionary] = _paths.duplicate();
		if (_has_fill && _current_fill_poly.size() >= 3) :
			all_paths.append({"kind": "fill", "style": _fill_style, "points": _current_fill_poly});
		if (_has_line && _current_line_poly.size() >= 2) :
			all_paths.append({"kind": "line", "style": _line_style, "points": _current_line_poly});
		for p : Dictionary in all_paths :
			var pts : PackedVector2Array = p.points;
			if (p.kind == "fill") :
				var poly : PackedVector2Array = pts;
				if (poly.size() >= 3 && poly[0].is_equal_approx(poly[poly.size() - 1])) :
					poly = poly.slice(0, poly.size() - 1);
				if (poly.size() < 3) : continue;
				var indices : PackedInt32Array = Geometry2D.triangulate_polygon(poly);
				if (indices.is_empty()) : continue;
				var verts := PackedVector2Array();
				verts.resize(indices.size());
				for i : int in range(indices.size()) :
					var v : Vector2 = poly[indices[i]];
					verts[i] = v;
					bounds = bounds.expand(v) if has_b else Rect2(v, Vector2.ZERO);
					has_b = true;
				_cached_batches.append({"vertices": verts, "fill": p.style});
			elif (p.kind == "line") :
				var w : float = p.style.width;
				var verts : PackedVector2Array = As3Graphics._build_stroke_triangles(pts, w);
				if (verts.is_empty()) : continue;
				for v : Vector2 in verts :
					bounds = bounds.expand(v) if has_b else Rect2(v, Vector2.ZERO);
					has_b = true;
				_cached_batches.append({"vertices": verts, "fill": {"type": 0, "color": p.style.color}});
		_cached_bounds = bounds;

	func get_bounds() -> Rect2 :
		_rebuild_cache();
		return _cached_bounds;

	func get_batches() -> Array[Dictionary] :
		_rebuild_cache();
		return _cached_batches;

	func hit_test_local(pt : Vector2) -> bool :
		_rebuild_cache();
		if (!_cached_bounds.has_area() || !_cached_bounds.has_point(pt)) :
			return false;
		var all_paths : Array[Dictionary] = _paths.duplicate();
		if (_has_fill && _current_fill_poly.size() >= 3) :
			all_paths.append({"kind": "fill", "style": _fill_style, "points": _current_fill_poly});
		if (_has_line && _current_line_poly.size() >= 2) :
			all_paths.append({"kind": "line", "style": _line_style, "points": _current_line_poly});
		for p : Dictionary in all_paths :
			var pts : PackedVector2Array = p.points;
			if (p.kind == "fill" && pts.size() >= 3) :
				if (Geometry2D.is_point_in_polygon(pt, pts)) :
					return true;
			elif (p.kind == "line" && pts.size() >= 2) :
				var half_sq : float = pow(p.style.width * 0.5, 2.0);
				for i : int in range(pts.size() - 1) :
					var closest : Vector2 = Geometry2D.get_closest_point_to_segment(pt, pts[i], pts[i + 1]);
					if (pt.distance_squared_to(closest) <= half_sq) :
						return true;
		return false;

	func collect_render(xform : Transform2D, mult : Color, add : Color, entries : Array[Dictionary]) -> void :
		var batches : Array[Dictionary] = get_batches();
		if (batches.is_empty()) :
			return;
		var world_bounds : Rect2 = As3DisplayObject._transform_rect(xform, _cached_bounds);
		entries.append({"graphics_batches": batches, "graphics_key": Vector2i(get_instance_id(), _revision),
			"matrix": xform, "rect": world_bounds, "multiply": mult, "add": add});

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"clear": profile_calls += 1; m_clear(); return null;
			"beginFill":
				profile_calls += 1;
				m_beginFill(As3Rt.u32(args[0]), As3Rt.num(args[1]) if args.size() > 1 else 1.0);
				return null;
			"beginGradientFill":
				profile_calls += 1;
				m_beginGradientFill(As3Rt.to_str(args[0]), args[1], args[2], args[3],
					args[4] if args.size() > 4 else null,
					As3Rt.to_str(args[5]) if args.size() > 5 else "pad",
					As3Rt.to_str(args[6]) if args.size() > 6 else "rgb",
					As3Rt.num(args[7]) if args.size() > 7 else 0.0);
				return null;
			"beginBitmapFill":
				profile_calls += 1;
				m_beginBitmapFill(args[0], args[1] if args.size() > 1 else null,
					As3Rt.truthy(args[2]) if args.size() > 2 else true,
					As3Rt.truthy(args[3]) if args.size() > 3 else false);
				return null;
			"endFill": profile_calls += 1; m_endFill(); return null;
			"lineStyle":
				profile_calls += 1;
				m_lineStyle(args[0] if args.size() > 0 else NAN,
					As3Rt.u32(args[1]) if args.size() > 1 else 0,
					As3Rt.num(args[2]) if args.size() > 2 else 1.0,
					As3Rt.truthy(args[3]) if args.size() > 3 else false,
					As3Rt.to_str(args[4]) if args.size() > 4 else "normal",
					args[5] if args.size() > 5 else null,
					args[6] if args.size() > 6 else null,
					As3Rt.num(args[7]) if args.size() > 7 else 3.0);
				return null;
			"moveTo": profile_calls += 1; m_moveTo(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"lineTo": profile_calls += 1; m_lineTo(As3Rt.num(args[0]), As3Rt.num(args[1])); return null;
			"curveTo": profile_calls += 1; m_curveTo(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]), As3Rt.num(args[3])); return null;
			"cubicCurveTo":
				profile_calls += 1;
				m_cubicCurveTo(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]),
					As3Rt.num(args[3]), As3Rt.num(args[4]), As3Rt.num(args[5]));
				return null;
			"drawRect": profile_calls += 1; m_drawRect(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]), As3Rt.num(args[3])); return null;
			"drawRoundRect":
				profile_calls += 1;
				m_drawRoundRect(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]),
					As3Rt.num(args[3]), As3Rt.num(args[4]), args[5] if args.size() > 5 else NAN);
				return null;
			"drawRoundRectComplex":
				profile_calls += 1;
				m_drawRoundRectComplex(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]), As3Rt.num(args[3]),
					As3Rt.num(args[4]), As3Rt.num(args[5]), As3Rt.num(args[6]), As3Rt.num(args[7]));
				return null;
			"drawCircle": profile_calls += 1; m_drawCircle(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2])); return null;
			"drawEllipse": profile_calls += 1; m_drawEllipse(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.num(args[2]), As3Rt.num(args[3])); return null;
			"drawPath":
				profile_calls += 1;
				m_drawPath(args[0], args[1], As3Rt.to_str(args[2]) if args.size() > 2 else "evenOdd");
				return null;
			"copyFrom": profile_calls += 1; m_copyFrom(args[0]); return null;
		return super._as3_call(method_name, args);


class As3DisplayObject extends As3EventDispatcher:
	const BLEND_MODES : Dictionary = {
		"normal": 1, "layer": 2, "multiply": 3, "screen": 4,
		"lighten": 5, "darken": 6, "difference": 7, "add": 8,
		"subtract": 9, "invert": 10, "alpha": 11, "erase": 12,
		"overlay": 13, "hardlight": 14,
	};

	var _parent_ref : WeakRef;
	var f_x : float = 0.0;
	var f_y : float = 0.0;
	var f_visible : bool = true;
	var f_alpha : float = 1.0;
	var f_name : String = "";
	var f_blendMode : String = "normal";
	var f_mouseEnabled : bool = true;
	var f_cacheAsBitmap : bool = false;
	var f_opaqueBackground : Variant = null;
	var _matrix : Transform2D = Transform2D.IDENTITY;
	var _scale_x : float = 1.0;
	var _scale_y : float = 1.0;
	var _rotation : float = 0.0;
	var _skew : float = 0.0;
	var _scale_rot_cached : bool = true;
	var _color_transform : As3Geom.As3ColorTransform = As3Geom.As3ColorTransform.new();
	var _transform_obj : As3Geom.As3Transform;
	var _mask : As3DisplayObject = null;
	var _maskee_ref : WeakRef = null;
	var _scroll_rect : As3Geom.As3Rectangle = null;
	var _rectangles : Array[Dictionary] = [];
	var _render_filters : Array[Dictionary] = [];
	var _filters_arr : Variant = null;

	func _as3_class_name() -> String :
		return "flash.display.DisplayObject";

	func _as3_is_type(type_name : String) -> bool :
		return type_name in ["flash.display.DisplayObject", "flash.display.IBitmapDrawable",
			"flash.events.EventDispatcher", "flash.events.IEventDispatcher"] || super._as3_is_type(type_name);

	func _mark_dirty() -> void :
		if (domain != null) :
			domain.mark_render_dirty();

	func _is_mask() -> bool :
		return _maskee_ref != null && _maskee_ref.get_ref() != null;

	# Ruffle DisplayObjectBase::cache_scale_rotation() port
	func _cache_scale_rotation() -> void :
		if (!_scale_rot_cached) :
			_scale_rot_cached = true;
			var a : float = _matrix.x.x;
			var b : float = _matrix.x.y;
			var c : float = _matrix.y.x;
			var d : float = _matrix.y.y;
			var rot_x : float = atan2(b, a);
			var rot_y : float = atan2(-c, d);
			_rotation = rad_to_deg(rot_x);
			_scale_x = sqrt(a * a + b * b);
			_scale_y = sqrt(c * c + d * d);
			_skew = rot_y - rot_x;

	func get_local_matrix() -> Transform2D :
		_matrix.origin.x = f_x;
		_matrix.origin.y = f_y;
		return _matrix;

	func set_local_matrix(t : Transform2D) -> void :
		_matrix = t;
		f_x = t.origin.x;
		f_y = t.origin.y;
		_scale_rot_cached = false;
		_mark_dirty();

	func get_color_transform() -> As3Geom.As3ColorTransform :
		_color_transform.f_alphaMultiplier = f_alpha;
		return _color_transform;

	func set_color_transform(ct : As3Geom.As3ColorTransform) -> void :
		if (ct == null) :
			return;
		_color_transform = ct;
		f_alpha = ct.f_alphaMultiplier;
		_mark_dirty();

	func local_to_global_matrix() -> Transform2D :
		var m : Transform2D = get_local_matrix();
		var cur : Variant = _g_parent();
		var depth : int = 0;
		while cur is As3DisplayObject && depth < 128 :
			var parent_obj : As3DisplayObject = cur;
			if (parent_obj._scroll_rect != null) :
				m = Transform2D(0.0, Vector2(-parent_obj._scroll_rect.f_x, -parent_obj._scroll_rect.f_y)) * m;
			m = parent_obj.get_local_matrix() * m;
			cur = parent_obj._g_parent();
			depth += 1;
		return m;

	func global_to_local_matrix() -> Transform2D :
		var m : Transform2D = local_to_global_matrix();
		return m.affine_inverse() if absf(m.determinant()) > 1e-12 else Transform2D.IDENTITY;

	func concatenated_color_transform() -> As3Geom.As3ColorTransform :
		var chain : Array[As3DisplayObject] = [];
		var cur : Variant = self;
		var depth : int = 0;
		while cur is As3DisplayObject && depth < 128 :
			chain.append(cur);
			cur = (cur as As3DisplayObject)._g_parent();
			depth += 1;
		var acc := As3Geom.As3ColorTransform.new();
		for i : int in range(chain.size() - 1, -1, -1) :
			acc.m_concat(chain[i].get_color_transform());
		return acc;

	func _g_x() -> float : return f_x;
	func _s_x(v : float) -> void :
		if (f_x != v) : f_x = v; _matrix.origin.x = v; _mark_dirty();
	func _g_y() -> float : return f_y;
	func _s_y(v : float) -> void :
		if (f_y != v) : f_y = v; _matrix.origin.y = v; _mark_dirty();
	func _g_visible() -> bool : return f_visible;
	func _s_visible(v : bool) -> void :
		if (f_visible != v) : f_visible = v; _mark_dirty();
	func _g_alpha() -> float : return f_alpha;
	func _s_alpha(v : float) -> void :
		if (f_alpha != v) :
			f_alpha = v;
			_color_transform.f_alphaMultiplier = v;
			_mark_dirty();

	func _g_scaleX() -> float :
		_cache_scale_rotation();
		return _scale_x;

	func _s_scaleX(v : float) -> void :
		_cache_scale_rotation();
		_scale_x = v;
		var s : float = 0.0 if is_nan(v) else v;
		var rot : float = 0.0 if is_nan(_rotation) else deg_to_rad(_rotation);
		_matrix.x.x = cos(rot) * s;
		_matrix.x.y = sin(rot) * s;
		_mark_dirty();

	func _g_scaleY() -> float :
		_cache_scale_rotation();
		return _scale_y;

	func _s_scaleY(v : float) -> void :
		_cache_scale_rotation();
		_scale_y = v;
		var s : float = 0.0 if is_nan(v) else v;
		var rot : float = 0.0 if is_nan(_rotation) else deg_to_rad(_rotation);
		_matrix.y.x = -sin(rot + _skew) * s;
		_matrix.y.y = cos(rot + _skew) * s;
		_mark_dirty();

	func _g_rotation() -> float :
		_cache_scale_rotation();
		return _rotation;

	func _s_rotation(deg : float) -> void :
		_cache_scale_rotation();
		_rotation = deg;
		if (is_nan(deg)) :
			return;
		var rad : float = deg_to_rad(deg);
		var sx : float = 0.0 if is_nan(_scale_x) else _scale_x;
		var sy : float = 0.0 if is_nan(_scale_y) else _scale_y;
		_matrix.x.x = sx * cos(rad);
		_matrix.x.y = sx * sin(rad);
		_matrix.y.x = sy * -sin(rad + _skew);
		_matrix.y.y = sy * cos(rad + _skew);
		_mark_dirty();

	func _g_parent() -> Variant :
		return _parent_ref.get_ref() if _parent_ref != null else null;
	func _g_stage() -> Variant :
		if (domain == null) : return null;
		return domain.stage if domain.is_on_stage(self) else null;
	func _g_root() -> Variant :
		return domain.document if domain != null else null;
	func _g_mouseX() -> float :
		if (domain == null || domain.stage == null) : return 0.0;
		return (global_to_local_matrix() * Vector2(domain.stage.f_mouseX, domain.stage.f_mouseY)).x;
	func _g_mouseY() -> float :
		if (domain == null || domain.stage == null) : return 0.0;
		return (global_to_local_matrix() * Vector2(domain.stage.f_mouseX, domain.stage.f_mouseY)).y;

	func _g_transform() -> As3Geom.As3Transform :
		if (_transform_obj == null) :
			_transform_obj = As3Geom.As3Transform.new(self);
		return _transform_obj;

	func _g_blendMode() -> String : return f_blendMode;
	func _s_blendMode(v : String) -> void :
		if (f_blendMode != v) :
			f_blendMode = v;
			_mark_dirty();

	func _g_mask() -> Variant : return _mask;
	func _s_mask(v : Variant) -> void :
		if (_mask != null) :
			_mask._maskee_ref = null;
		if (v is As3DisplayObject) :
			var m : As3DisplayObject = v;
			if (m._maskee_ref != null) :
				var old_maskee : Variant = m._maskee_ref.get_ref();
				if (old_maskee is As3DisplayObject) :
					old_maskee._mask = null;
			_gc_write(m);
			_mask = m;
			m._maskee_ref = weakref(self);
		else :
			_mask = null;
		_mark_dirty();

	func _g_scrollRect() -> Variant :
		return _scroll_rect.m_clone() if _scroll_rect != null else null;

	func _s_scrollRect(v : Variant) -> void :
		if (v is As3Geom.As3Rectangle) :
			_scroll_rect = (v as As3Geom.As3Rectangle).m_clone();
		else :
			_scroll_rect = null;
		_mark_dirty();

	static func _transform_rect(m : Transform2D, r : Rect2) -> Rect2 :
		if (!r.has_area()) :
			return Rect2();
		var p0 : Vector2 = m * r.position;
		var p1 : Vector2 = m * Vector2(r.end.x, r.position.y);
		var p2 : Vector2 = m * r.end;
		var p3 : Vector2 = m * Vector2(r.position.x, r.end.y);
		var min_v : Vector2 = p0.min(p1).min(p2).min(p3);
		var max_v : Vector2 = p0.max(p1).max(p2).max(p3);
		return Rect2(min_v, max_v - min_v);

	func _get_bounds_rect() -> Rect2 :
		var b := Rect2();
		var has_b : bool = false;
		for r : Dictionary in _rectangles :
			b = b.merge(r.rect) if has_b else r.rect;
			has_b = true;
		return b;

	func _get_parent_bounds_rect() -> Rect2 :
		var local_b : Rect2 = _get_bounds_rect();
		if (_scroll_rect != null) :
			local_b = Rect2(Vector2.ZERO, Vector2(maxf(0.0, _scroll_rect.f_width), maxf(0.0, _scroll_rect.f_height)));
		return As3DisplayObject._transform_rect(get_local_matrix(), local_b);

	func _g_width() -> float : return _get_parent_bounds_rect().size.x;
	func _s_width(v : float) -> void :
		var cur_w : float = _get_bounds_rect().size.x;
		if (cur_w > 0.0) :
			_s_scaleX(v / cur_w);

	func _g_height() -> float : return _get_parent_bounds_rect().size.y;
	func _s_height(v : float) -> void :
		var cur_h : float = _get_bounds_rect().size.y;
		if (cur_h > 0.0) :
			_s_scaleY(v / cur_h);

	func m_localToGlobal(pt : Variant) -> As3Geom.As3Point :
		if (!(pt is As3Geom.As3Point)) :
			return As3Geom.As3Point.new();
		var p : Vector2 = local_to_global_matrix() * Vector2(pt.f_x, pt.f_y);
		return As3Geom.As3Point.new(p.x, p.y);

	func m_globalToLocal(pt : Variant) -> As3Geom.As3Point :
		if (!(pt is As3Geom.As3Point)) :
			return As3Geom.As3Point.new();
		var p : Vector2 = global_to_local_matrix() * Vector2(pt.f_x, pt.f_y);
		return As3Geom.As3Point.new(p.x, p.y);

	func m_getBounds(target_space : Variant = null) -> As3Geom.As3Rectangle :
		var local_b : Rect2 = _get_bounds_rect();
		if (!local_b.has_area()) :
			return As3Geom.As3Rectangle.new();
		var m : Transform2D = Transform2D.IDENTITY;
		if (target_space is As3DisplayObject && target_space != self) :
			m = (target_space as As3DisplayObject).global_to_local_matrix() * local_to_global_matrix();
		var out : Rect2 = As3DisplayObject._transform_rect(m, local_b);
		return As3Geom.As3Rectangle.new(out.position.x, out.position.y, out.size.x, out.size.y);

	func m_getRect(target_space : Variant = null) -> As3Geom.As3Rectangle :
		return m_getBounds(target_space);

	func get_pixel_bounds() -> As3Geom.As3Rectangle :
		var g : Rect2 = As3DisplayObject._transform_rect(local_to_global_matrix(), _get_bounds_rect());
		return As3Geom.As3Rectangle.new(floorf(g.position.x), floorf(g.position.y), ceilf(g.size.x), ceilf(g.size.y));

	func m_hitTestPoint(x : float, y : float, shape_flag : bool = false) -> bool :
		var pt := Vector2(x, y);
		if (shape_flag) :
			var local_pt : Vector2 = global_to_local_matrix() * pt;
			return _hit_test_shape_local(local_pt, 0);
		var g : Rect2 = As3DisplayObject._transform_rect(local_to_global_matrix(), _get_bounds_rect());
		return g.has_area() && g.has_point(pt);

	func m_hitTestObject(obj : Variant) -> bool :
		if (!(obj is As3DisplayObject)) :
			return false;
		var a : Rect2 = As3DisplayObject._transform_rect(local_to_global_matrix(), _get_bounds_rect());
		var b_obj : As3DisplayObject = obj;
		var b : Rect2 = As3DisplayObject._transform_rect(b_obj.local_to_global_matrix(), b_obj._get_bounds_rect());
		return a.has_area() && b.has_area() && a.intersects(b);

	func _g_filters() -> Variant : return _filters_arr;
	func _s_filters(v : Variant) -> void :
		_gc_write(v);
		_filters_arr = v;
		_render_filters.clear();
		if (v is As3Data.As3Array) :
			for it : Variant in v.elements :
				if (it is As3Geom.As3BitmapFilter) :
					var rf : Dictionary = (it as As3Geom.As3BitmapFilter).to_render_filter();
					if (!rf.is_empty()) :
						_render_filters.append(rf);
		_mark_dirty();

	func _as3_get(key : Variant) -> Variant :
		match key :
			"x": profile_gets += 1; return f_x;
			"y": profile_gets += 1; return f_y;
			"scaleX": profile_gets += 1; return _g_scaleX();
			"scaleY": profile_gets += 1; return _g_scaleY();
			"rotation": profile_gets += 1; return _g_rotation();
			"visible": profile_gets += 1; return f_visible;
			"alpha": profile_gets += 1; return f_alpha;
			"name": profile_gets += 1; return f_name;
			"blendMode": profile_gets += 1; return f_blendMode;
			"mouseEnabled": profile_gets += 1; return f_mouseEnabled;
			"cacheAsBitmap": profile_gets += 1; return f_cacheAsBitmap;
			"opaqueBackground": profile_gets += 1; return f_opaqueBackground;
			"transform": profile_gets += 1; return _g_transform();
			"mask": profile_gets += 1; return _g_mask();
			"scrollRect": profile_gets += 1; return _g_scrollRect();
			"parent": profile_gets += 1; return _g_parent();
			"stage": profile_gets += 1; return _g_stage();
			"root": profile_gets += 1; return _g_root();
			"mouseX": profile_gets += 1; return _g_mouseX();
			"mouseY": profile_gets += 1; return _g_mouseY();
			"width": profile_gets += 1; return _g_width();
			"height": profile_gets += 1; return _g_height();
			"filters": profile_gets += 1; return _filters_arr;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"x": profile_sets += 1; _s_x(As3Rt.num(val)); return;
			"y": profile_sets += 1; _s_y(As3Rt.num(val)); return;
			"scaleX": profile_sets += 1; _s_scaleX(As3Rt.num(val)); return;
			"scaleY": profile_sets += 1; _s_scaleY(As3Rt.num(val)); return;
			"rotation": profile_sets += 1; _s_rotation(As3Rt.num(val)); return;
			"visible": profile_sets += 1; _s_visible(As3Rt.truthy(val)); return;
			"alpha": profile_sets += 1; _s_alpha(As3Rt.num(val)); return;
			"name": profile_sets += 1; f_name = As3Rt.to_str(val); return;
			"blendMode": profile_sets += 1; _s_blendMode(As3Rt.to_str(val)); return;
			"mouseEnabled": profile_sets += 1; f_mouseEnabled = As3Rt.truthy(val); return;
			"cacheAsBitmap": profile_sets += 1; f_cacheAsBitmap = As3Rt.truthy(val); return;
			"opaqueBackground": profile_sets += 1; f_opaqueBackground = val; _mark_dirty(); return;
			"mask": profile_sets += 1; _s_mask(val); return;
			"scrollRect": profile_sets += 1; _s_scrollRect(val); return;
			"width": profile_sets += 1; _s_width(As3Rt.num(val)); return;
			"height": profile_sets += 1; _s_height(As3Rt.num(val)); return;
			"filters": profile_sets += 1; _s_filters(val); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"localToGlobal": profile_calls += 1; return m_localToGlobal(args[0] if args.size() > 0 else null);
			"globalToLocal": profile_calls += 1; return m_globalToLocal(args[0] if args.size() > 0 else null);
			"getBounds": profile_calls += 1; return m_getBounds(args[0] if args.size() > 0 else null);
			"getRect": profile_calls += 1; return m_getRect(args[0] if args.size() > 0 else null);
			"hitTestPoint":
				profile_calls += 1;
				return m_hitTestPoint(As3Rt.num(args[0]), As3Rt.num(args[1]), As3Rt.truthy(args[2]) if args.size() > 2 else false);
			"hitTestObject":
				profile_calls += 1;
				return m_hitTestObject(args[0] if args.size() > 0 else null);
		return super._as3_call(method_name, args);

	func _collect_render(parent_xform : Transform2D, parent_mult : Color, parent_add : Color,
			depth : int, output : Array[Dictionary], as_mask : bool = false) -> void :
		if ((!f_visible && !as_mask) || depth >= 128) :
			return;
		if (!as_mask && _is_mask()) :
			return;
		var world_xform : Transform2D = parent_xform * get_local_matrix();
		var ct : As3Geom.As3ColorTransform = get_color_transform();
		var c_mult : Color = ct.mult_color();
		var c_add : Color = ct.offset_color_norm();
		var world_mult : Color = Color(
			parent_mult.r * c_mult.r, parent_mult.g * c_mult.g,
			parent_mult.b * c_mult.b, parent_mult.a * c_mult.a);
		var world_add : Color = Color(
			parent_add.r + parent_mult.r * c_add.r, parent_add.g + parent_mult.g * c_add.g,
			parent_add.b + parent_mult.b * c_add.b, parent_add.a + parent_mult.a * c_add.a);
		var blend_int : int = BLEND_MODES.get(f_blendMode, 1);
		var needs_group : bool = !as_mask && (!_render_filters.is_empty() || blend_int >= 2 || _mask != null || _scroll_rect != null);
		var content_xform : Transform2D = world_xform;
		if (_scroll_rect != null) :
			content_xform = world_xform * Transform2D(0.0, Vector2(-_scroll_rect.f_x, -_scroll_rect.f_y));
		var entries : Array[Dictionary] = [];
		_collect_self_render(content_xform, world_mult, world_add, entries);
		for r : Dictionary in _rectangles :
			var rect : Rect2 = r.rect;
			var mat : Transform2D = content_xform * Transform2D(Vector2(rect.size.x, 0.0), Vector2(0.0, rect.size.y), rect.position);
			var col : Color = r.color;
			entries.append({"rect": As3DisplayObject._transform_rect(content_xform, rect), "matrix": mat,
				"color": col, "multiply": world_mult, "add": world_add});
		_collect_children_render(content_xform, world_mult, world_add, depth + 1, entries);
		if (needs_group && !entries.is_empty()) :
			var mask_entries : Array[Dictionary] = [];
			if (_mask != null) :
				_mask._collect_render(_mask.local_to_global_matrix() * _mask.get_local_matrix().affine_inverse(),
					Color.WHITE, Color(0, 0, 0, 0), depth + 1, mask_entries, true);
			if (_scroll_rect != null) :
				var clip_r := Rect2(0.0, 0.0, maxf(0.0, _scroll_rect.f_width), maxf(0.0, _scroll_rect.f_height));
				var clip_mat : Transform2D = world_xform * Transform2D(Vector2(clip_r.size.x, 0.0), Vector2(0.0, clip_r.size.y), clip_r.position);
				mask_entries.append({"rect": As3DisplayObject._transform_rect(world_xform, clip_r),
					"matrix": clip_mat, "color": Color.WHITE, "multiply": Color.WHITE, "add": Color(0, 0, 0, 0)});
			output.append({"children": entries, "filters": _render_filters, "blend": blend_int, "masks": mask_entries});
		else :
			output.append_array(entries);

	func _collect_self_render(_xform : Transform2D, _mult : Color, _add : Color, _entries : Array[Dictionary]) -> void :
		pass;

	func _collect_children_render(_xform : Transform2D, _mult : Color, _add : Color, _depth : int, _entries : Array[Dictionary]) -> void :
		pass;

	func _hit_test(point : Vector2, depth : int) -> As3DisplayObject :
		if (!f_visible || depth >= 128 || _is_mask()) :
			return null;
		var m : Transform2D = get_local_matrix();
		if (absf(m.determinant()) < 1e-12) :
			return null;
		var local : Vector2 = m.affine_inverse() * point;
		if (_scroll_rect != null) :
			var sr := Rect2(0.0, 0.0, _scroll_rect.f_width, _scroll_rect.f_height);
			if (!sr.has_point(local)) :
				return null;
			local += Vector2(_scroll_rect.f_x, _scroll_rect.f_y);
		var child_hit : As3DisplayObject = _hit_test_children(local, depth + 1);
		if (child_hit != null) :
			return child_hit;
		if (!f_mouseEnabled) :
			return null;
		if (_hit_test_self_local(local)) :
			return self;
		return null;

	func _hit_test_self_local(local : Vector2) -> bool :
		for r : Dictionary in _rectangles :
			if (r.color.a > 0.0 && r.rect.has_point(local)) :
				return true;
		return false;

	func _hit_test_shape_local(local : Vector2, depth : int) -> bool :
		if (depth >= 128) :
			return false;
		return _hit_test_self_local(local);

	func _hit_test_children(_local : Vector2, _depth : int) -> As3DisplayObject :
		return null;


class As3DisplayObjectContainer extends As3DisplayObject:
	var _children : Array[As3DisplayObject] = [];
	var f_mouseChildren : bool = true;
	var f_tabChildren : bool = true;

	func _as3_class_name() -> String :
		return "flash.display.DisplayObjectContainer";

	func _as3_is_type(type_name : String) -> bool :
		return type_name in ["flash.display.DisplayObjectContainer", "flash.display.InteractiveObject"] || super._as3_is_type(type_name);

	func _g_numChildren() -> int :
		return _children.size();

	func _dispatch_added_subtree(node : As3DisplayObject, on_stage : bool) -> void :
		var ev := As3Event.new("added", true);
		node.m_dispatchEvent(ev);
		if (on_stage) :
			_broadcast_stage_event(node, "addedToStage");

	func _broadcast_stage_event(node : As3DisplayObject, type : String) -> void :
		var ev := As3Event.new(type, false);
		node.m_dispatchEvent(ev);
		if (node is As3DisplayObjectContainer) :
			var snap : Array = (node as As3DisplayObjectContainer)._children.duplicate();
			for c : As3DisplayObject in snap :
				_broadcast_stage_event(c, type);

	func m_addChild(child : As3DisplayObject) -> As3DisplayObject :
		return m_addChildAt(child, _children.size());

	func m_addChildAt(child : As3DisplayObject, idx : int) -> As3DisplayObject :
		if (child == null || child == self) :
			return null;
		var old_parent : Variant = child._g_parent();
		if (old_parent == self) :
			_children.erase(child);
			idx = clampi(idx, 0, _children.size());
			_children.insert(idx, child);
			_mark_dirty();
			return child;
		if (old_parent is As3DisplayObjectContainer) :
			old_parent.m_removeChild(child);
		child._parent_ref = weakref(self);
		if (child.domain == null) :
			child.domain = domain;
		_gc_write(child);
		idx = clampi(idx, 0, _children.size());
		_children.insert(idx, child);
		_mark_dirty();
		var on_stage : bool = domain != null && domain.is_on_stage(self);
		_dispatch_added_subtree(child, on_stage);
		return child;

	func m_removeChild(child : As3DisplayObject) -> As3DisplayObject :
		if (child != null && _children.has(child)) :
			var was_on_stage : bool = domain != null && domain.is_on_stage(child);
			var ev := As3Event.new("removed", true);
			child.m_dispatchEvent(ev);
			if (was_on_stage) :
				_broadcast_stage_event(child, "removedFromStage");
			_children.erase(child);
			child._parent_ref = null;
			_mark_dirty();
		return child;

	func m_removeChildAt(idx : int) -> As3DisplayObject :
		if (idx < 0 || idx >= _children.size()) :
			return null;
		return m_removeChild(_children[idx]);

	func m_removeChildren(begin_idx : int = 0, end_idx : int = 2147483647) -> void :
		var hi : int = mini(end_idx, _children.size() - 1);
		for i : int in range(hi, maxi(0, begin_idx) - 1, -1) :
			m_removeChildAt(i);

	func m_getChildAt(idx : int) -> As3DisplayObject :
		return _children[idx] if idx >= 0 && idx < _children.size() else null;

	func m_getChildByName(name : String) -> As3DisplayObject :
		for c : As3DisplayObject in _children :
			if (c.f_name == name) :
				return c;
		return null;

	func m_getChildIndex(child : As3DisplayObject) -> int :
		return _children.find(child);

	func m_setChildIndex(child : As3DisplayObject, idx : int) -> void :
		var cur : int = _children.find(child);
		if (cur < 0) :
			return;
		_children.remove_at(cur);
		_children.insert(clampi(idx, 0, _children.size()), child);
		_mark_dirty();

	func m_swapChildren(c1 : As3DisplayObject, c2 : As3DisplayObject) -> void :
		var i1 : int = _children.find(c1);
		var i2 : int = _children.find(c2);
		if (i1 >= 0 && i2 >= 0) :
			m_swapChildrenAt(i1, i2);

	func m_swapChildrenAt(i1 : int, i2 : int) -> void :
		if (i1 >= 0 && i1 < _children.size() && i2 >= 0 && i2 < _children.size() && i1 != i2) :
			var tmp : As3DisplayObject = _children[i1];
			_children[i1] = _children[i2];
			_children[i2] = tmp;
			_mark_dirty();

	func m_contains(child : Variant) -> bool :
		var cur : Variant = child;
		var depth : int = 0;
		while cur is As3DisplayObject && depth < 128 :
			if (cur == self) :
				return true;
			cur = (cur as As3DisplayObject)._g_parent();
			depth += 1;
		return false;

	func m_getObjectsUnderPoint(pt : Variant) -> As3Data.As3Array :
		var out : Array = [];
		if (pt is As3Geom.As3Point) :
			var gp := Vector2(pt.f_x, pt.f_y);
			_collect_under_point(gp, out, 0);
		return As3Data.As3Array.new(out, false, true);

	func _collect_under_point(global_pt : Vector2, out : Array, depth : int) -> void :
		if (depth >= 128) : return;
		for c : As3DisplayObject in _children :
			if (!c.f_visible || c._is_mask()) : continue;
			if (c.m_hitTestPoint(global_pt.x, global_pt.y, true)) :
				out.append(c);
			if (c is As3DisplayObjectContainer) :
				(c as As3DisplayObjectContainer)._collect_under_point(global_pt, out, depth + 1);

	func _as3_get(key : Variant) -> Variant :
		match key :
			"numChildren": profile_gets += 1; return _children.size();
			"mouseChildren": profile_gets += 1; return f_mouseChildren;
			"tabChildren": profile_gets += 1; return f_tabChildren;
		var named : As3DisplayObject = m_getChildByName(str(key)) if key is String else null;
		if (named != null) :
			return named;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"mouseChildren": profile_sets += 1; f_mouseChildren = As3Rt.truthy(val); return;
			"tabChildren": profile_sets += 1; f_tabChildren = As3Rt.truthy(val); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"addChild": profile_calls += 1; return m_addChild(args[0]);
			"addChildAt": profile_calls += 1; return m_addChildAt(args[0], As3Rt.i32(args[1]));
			"removeChild": profile_calls += 1; return m_removeChild(args[0]);
			"removeChildAt": profile_calls += 1; return m_removeChildAt(As3Rt.i32(args[0]));
			"removeChildren":
				profile_calls += 1;
				m_removeChildren(As3Rt.i32(args[0]) if args.size() > 0 else 0,
					As3Rt.i32(args[1]) if args.size() > 1 else 2147483647);
				return null;
			"getChildAt": profile_calls += 1; return m_getChildAt(As3Rt.i32(args[0]));
			"getChildByName": profile_calls += 1; return m_getChildByName(As3Rt.to_str(args[0]));
			"getChildIndex": profile_calls += 1; return m_getChildIndex(args[0]);
			"setChildIndex": profile_calls += 1; m_setChildIndex(args[0], As3Rt.i32(args[1])); return null;
			"swapChildren": profile_calls += 1; m_swapChildren(args[0], args[1]); return null;
			"swapChildrenAt": profile_calls += 1; m_swapChildrenAt(As3Rt.i32(args[0]), As3Rt.i32(args[1])); return null;
			"contains": profile_calls += 1; return m_contains(args[0]);
			"getObjectsUnderPoint": profile_calls += 1; return m_getObjectsUnderPoint(args[0]);
		return super._as3_call(method_name, args);

	func _collect_children_render(xform : Transform2D, mult : Color, add : Color, depth : int, entries : Array[Dictionary]) -> void :
		for c : As3DisplayObject in _children :
			c._collect_render(xform, mult, add, depth, entries);

	func _hit_test_children(local : Vector2, depth : int) -> As3DisplayObject :
		for i : int in range(_children.size() - 1, -1, -1) :
			var hit : As3DisplayObject = _children[i]._hit_test(local, depth);
			if (hit != null) :
				return hit if f_mouseChildren else (self if f_mouseEnabled else null);
		return null;

	func _hit_test_shape_local(local : Vector2, depth : int) -> bool :
		if (super._hit_test_shape_local(local, depth)) :
			return true;
		for c : As3DisplayObject in _children :
			var cm : Transform2D = c.get_local_matrix();
			if (absf(cm.determinant()) < 1e-12) : continue;
			if (c._hit_test_shape_local(cm.affine_inverse() * local, depth + 1)) :
				return true;
		return false;

	func _get_bounds_rect() -> Rect2 :
		var b : Rect2 = super._get_bounds_rect();
		var has_b : bool = b.has_area();
		for c : As3DisplayObject in _children :
			if (c._is_mask()) : continue;
			var cb : Rect2 = c._get_parent_bounds_rect();
			if (cb.has_area()) :
				b = b.merge(cb) if has_b else cb;
				has_b = true;
		return b;


class As3Shape extends As3DisplayObject:
	var _graphics : As3Graphics;

	func _as3_class_name() -> String :
		return "flash.display.Shape";

	func _as3_is_type(type_name : String) -> bool :
		return type_name == "flash.display.Shape" || super._as3_is_type(type_name);

	func _g_graphics() -> As3Graphics :
		if (_graphics == null) :
			_graphics = As3Graphics.new(self);
		return _graphics;

	func _as3_get(key : Variant) -> Variant :
		if (key == "graphics") :
			profile_gets += 1;
			return _g_graphics();
		return super._as3_get(key);

	func _get_bounds_rect() -> Rect2 :
		var b : Rect2 = super._get_bounds_rect();
		if (_graphics != null) :
			var gb : Rect2 = _graphics.get_bounds();
			if (gb.has_area()) :
				b = b.merge(gb) if b.has_area() else gb;
		return b;

	func _hit_test_self_local(local : Vector2) -> bool :
		if (_graphics != null && _graphics.hit_test_local(local)) :
			return true;
		return super._hit_test_self_local(local);

	func _collect_self_render(xform : Transform2D, mult : Color, add : Color, entries : Array[Dictionary]) -> void :
		if (_graphics != null) :
			_graphics.collect_render(xform, mult, add, entries);


## flash.display.SimpleButton — mirrors Ruffle's display_object/avm2_button.rs.
class As3SimpleButton extends As3DisplayObject:
	var f_upState : As3DisplayObject = null;
	var f_overState : As3DisplayObject = null;
	var f_downState : As3DisplayObject = null;
	var f_hitTestState : As3DisplayObject = null;
	var f_enabled : bool = true;
	var f_useHandCursor : bool = true;
	var f_trackAsMenu : bool = false;
	var _button_state : String = "up";

	func _init(dom : Variant = null, up : Variant = null, over : Variant = null,
			down : Variant = null, hit : Variant = null) -> void :
		super._init(dom);
		f_upState = up if up is As3DisplayObject else null;
		f_overState = over if over is As3DisplayObject else null;
		f_downState = down if down is As3DisplayObject else null;
		f_hitTestState = hit if hit is As3DisplayObject else null;

	func _as3_class_name() -> String :
		return "flash.display.SimpleButton";

	func _as3_is_type(type_name : String) -> bool :
		return type_name in ["flash.display.SimpleButton", "flash.display.InteractiveObject"] || super._as3_is_type(type_name);

	func _active_state_display() -> As3DisplayObject :
		if (!f_enabled) :
			return f_upState;
		match _button_state :
			"down": return f_downState if f_downState != null else f_upState;
			"over": return f_overState if f_overState != null else f_upState;
		return f_upState;

	func set_button_state(state : String) -> void :
		if (_button_state != state) :
			_button_state = state;
			_mark_dirty();

	func _get_bounds_rect() -> Rect2 :
		var active : As3DisplayObject = _active_state_display();
		return active._get_parent_bounds_rect() if active != null else Rect2();

	func _hit_test_self_local(local : Vector2) -> bool :
		var hit_obj : As3DisplayObject = f_hitTestState if f_hitTestState != null else f_upState;
		if (hit_obj == null) :
			return false;
		var hm : Transform2D = hit_obj.get_local_matrix();
		if (absf(hm.determinant()) < 1e-12) :
			return false;
		return hit_obj._hit_test_shape_local(hm.affine_inverse() * local, 1);

	func _collect_self_render(xform : Transform2D, mult : Color, add : Color, entries : Array[Dictionary]) -> void :
		var active : As3DisplayObject = _active_state_display();
		if (active != null) :
			active._collect_render(xform, mult, add, 1, entries);

	func _as3_get(key : Variant) -> Variant :
		match key :
			"upState": return f_upState;
			"overState": return f_overState;
			"downState": return f_downState;
			"hitTestState": return f_hitTestState;
			"enabled": return f_enabled;
			"useHandCursor": return f_useHandCursor;
			"trackAsMenu": return f_trackAsMenu;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"upState": _gc_write(val); f_upState = val if val is As3DisplayObject else null; _mark_dirty(); return;
			"overState": _gc_write(val); f_overState = val if val is As3DisplayObject else null; _mark_dirty(); return;
			"downState": _gc_write(val); f_downState = val if val is As3DisplayObject else null; _mark_dirty(); return;
			"hitTestState": _gc_write(val); f_hitTestState = val if val is As3DisplayObject else null; _mark_dirty(); return;
			"enabled": f_enabled = As3Rt.truthy(val); _mark_dirty(); return;
			"useHandCursor": f_useHandCursor = As3Rt.truthy(val); return;
			"trackAsMenu": f_trackAsMenu = As3Rt.truthy(val); return;
		super._as3_set(key, val);


class As3FrameLabel extends As3Object:
	var f_name : String = "";
	var f_frame : int = 1;

	func _init(name : String = "", frame : int = 1) -> void :
		f_name = name;
		f_frame = frame;

	func _as3_class_name() -> String :
		return "flash.display.FrameLabel";

	func _as3_get(key : Variant) -> Variant :
		match key :
			"name": return f_name;
			"frame": return f_frame;
		return super._as3_get(key);


class As3Scene extends As3Object:
	var f_name : String = "Scene 1";
	var f_labels : Variant = null;
	var f_numFrames : int = 1;

	func _init(name : String = "Scene 1", labels : Variant = null, num_frames : int = 1) -> void :
		f_name = name;
		f_labels = labels if labels != null else As3Data.As3Array.new([], false, true);
		f_numFrames = maxi(1, num_frames);

	func _as3_class_name() -> String :
		return "flash.display.Scene";

	func _as3_get(key : Variant) -> Variant :
		match key :
			"name": return f_name;
			"labels": return f_labels;
			"numFrames": return f_numFrames;
		return super._as3_get(key);


class As3Sprite extends As3DisplayObjectContainer:
	var _graphics : As3Graphics;
	var f_buttonMode : bool = false;
	var f_useHandCursor : bool = true;
	var f_hitArea : Variant = null;

	func _as3_class_name() -> String :
		return "flash.display.Sprite";

	func _as3_is_type(type_name : String) -> bool :
		return type_name == "flash.display.Sprite" || super._as3_is_type(type_name);

	func _g_graphics() -> As3Graphics :
		if (_graphics == null) :
			_graphics = As3Graphics.new(self);
		return _graphics;

	func _get_bounds_rect() -> Rect2 :
		var b : Rect2 = super._get_bounds_rect();
		if (_graphics != null) :
			var gb : Rect2 = _graphics.get_bounds();
			if (gb.has_area()) :
				b = b.merge(gb) if b.has_area() else gb;
		return b;

	func _hit_test_self_local(local : Vector2) -> bool :
		if (_graphics != null && _graphics.hit_test_local(local)) :
			return true;
		return super._hit_test_self_local(local);

	func _collect_self_render(xform : Transform2D, mult : Color, add : Color, entries : Array[Dictionary]) -> void :
		if (_graphics != null) :
			_graphics.collect_render(xform, mult, add, entries);

	func m_startDrag(lock_center : bool = false, bounds : Variant = null) -> void :
		if (domain != null && domain.has_method("start_drag")) :
			domain.start_drag(self, lock_center, bounds);

	func m_stopDrag() -> void :
		if (domain != null && domain.has_method("stop_drag")) :
			domain.stop_drag();

	func _as3_get(key : Variant) -> Variant :
		match key :
			"graphics": profile_gets += 1; return _g_graphics();
			"buttonMode": profile_gets += 1; return f_buttonMode;
			"useHandCursor": profile_gets += 1; return f_useHandCursor;
			"hitArea": profile_gets += 1; return f_hitArea;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"buttonMode": profile_sets += 1; f_buttonMode = As3Rt.truthy(val); return;
			"useHandCursor": profile_sets += 1; f_useHandCursor = As3Rt.truthy(val); return;
			"hitArea": profile_sets += 1; _gc_write(val); f_hitArea = val; return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"startDrag":
				profile_calls += 1;
				m_startDrag(As3Rt.truthy(args[0]) if args.size() > 0 else false, args[1] if args.size() > 1 else null);
				return null;
			"stopDrag":
				profile_calls += 1;
				m_stopDrag();
				return null;
		return super._as3_call(method_name, args);


## flash.display.MovieClip — mirrors Ruffle's display_object/movie_clip.rs.
class As3MovieClip extends As3Sprite:
	var f_currentFrame : int = 1;
	var f_totalFrames : int = 1;
	var f_isPlaying : bool = true;
	var f_enabled : bool = true;
	var f_trackAsMenu : bool = false;
	var _frame_scripts : Dictionary = {};
	var _labels : Dictionary = {};
	var _scenes : Array[As3Scene] = [];
	var _last_executed_frame : int = -1;

	func _init(dom : Variant = null) -> void :
		super._init(dom);
		if (domain != null && domain.has_method("register_movie_clip")) :
			domain.register_movie_clip(self);

	func _as3_class_name() -> String :
		return "flash.display.MovieClip";

	func _as3_is_type(type_name : String) -> bool :
		return type_name == "flash.display.MovieClip" || super._as3_is_type(type_name);

	func configure_timeline(total_frames : int, labels : Dictionary = {}) -> void :
		f_totalFrames = maxi(1, total_frames);
		_labels = labels.duplicate();
		if (f_totalFrames <= 1) :
			f_isPlaying = false;

	func _resolve_frame(frame : Variant) -> int :
		if (frame is String) :
			if (_labels.has(frame)) :
				return clampi(int(_labels[frame]), 1, f_totalFrames);
			if (frame.is_valid_int()) :
				return clampi(int(frame), 1, f_totalFrames);
			return f_currentFrame;
		return clampi(As3Rt.i32(frame), 1, f_totalFrames);

	func m_addFrameScript(a0 : Variant = null, a1 : Variant = null, a2 : Variant = null, a3 : Variant = null) -> void :
		var pairs : Array = [a0, a1, a2, a3];
		_add_frame_script_args(pairs);

	func _add_frame_script_args(args : Array) -> void :
		var i : int = 0;
		while i + 1 < args.size() :
			if (args[i] != null) :
				var idx : int = As3Rt.i32(args[i]);
				var cb : Variant = args[i + 1];
				if (cb is Callable) :
					_frame_scripts[idx] = cb;
					if (domain != null && self == domain.document) :
						domain.register_frame_script(idx, cb);
				elif (cb == null) :
					_frame_scripts.erase(idx);
			i += 2;

	func _run_frame_script_for_current() -> void :
		var idx : int = f_currentFrame - 1;
		if (idx == _last_executed_frame) :
			return;
		_last_executed_frame = idx;
		if (_frame_scripts.has(idx)) :
			var cb : Variant = _frame_scripts[idx];
			if (cb is Callable) :
				(cb as Callable).call();

	func advance_timeline() -> void :
		if (!f_isPlaying || f_totalFrames <= 1) :
			return;
		f_currentFrame = (f_currentFrame % f_totalFrames) + 1;
		_mark_dirty();
		_run_frame_script_for_current();

	func m_stop() -> Variant :
		f_isPlaying = false;
		return null;

	func m_play() -> Variant :
		f_isPlaying = true;
		return null;

	func m_gotoAndPlay(frame : Variant, _scene : Variant = null) -> void :
		f_currentFrame = _resolve_frame(frame);
		f_isPlaying = true;
		_last_executed_frame = -1;
		_mark_dirty();
		_run_frame_script_for_current();

	func m_gotoAndStop(frame : Variant, _scene : Variant = null) -> void :
		f_currentFrame = _resolve_frame(frame);
		f_isPlaying = false;
		_last_executed_frame = -1;
		_mark_dirty();
		_run_frame_script_for_current();

	func m_nextFrame() -> void :
		m_gotoAndStop(mini(f_currentFrame + 1, f_totalFrames));

	func m_prevFrame() -> void :
		m_gotoAndStop(maxi(f_currentFrame - 1, 1));

	func _g_currentFrameLabel() -> Variant :
		for name : String in _labels :
			if (int(_labels[name]) == f_currentFrame) :
				return name;
		return null;

	func _g_currentLabel() -> Variant :
		var best_frame : int = -1;
		var best_name : Variant = null;
		for name : String in _labels :
			var f : int = int(_labels[name]);
			if (f <= f_currentFrame && f > best_frame) :
				best_frame = f;
				best_name = name;
		return best_name;

	func _g_currentLabels() -> As3Data.As3Array :
		var out : Array = [];
		for name : String in _labels :
			out.append(As3FrameLabel.new(name, int(_labels[name])));
		return As3Data.As3Array.new(out, false, true);

	func _g_scenes() -> As3Data.As3Array :
		if (_scenes.is_empty()) :
			_scenes.append(As3Scene.new("Scene 1", _g_currentLabels(), f_totalFrames));
		return As3Data.As3Array.new(_scenes.duplicate(), false, true);

	func _g_currentScene() -> As3Scene :
		if (_scenes.is_empty()) :
			_scenes.append(As3Scene.new("Scene 1", _g_currentLabels(), f_totalFrames));
		return _scenes[0];

	func _as3_get(key : Variant) -> Variant :
		match key :
			"currentFrame": profile_gets += 1; return f_currentFrame;
			"totalFrames": profile_gets += 1; return f_totalFrames;
			"framesLoaded": profile_gets += 1; return f_totalFrames;
			"isPlaying": profile_gets += 1; return f_isPlaying;
			"enabled": profile_gets += 1; return f_enabled;
			"trackAsMenu": profile_gets += 1; return f_trackAsMenu;
			"currentLabel": profile_gets += 1; return _g_currentLabel();
			"currentFrameLabel": profile_gets += 1; return _g_currentFrameLabel();
			"currentLabels": profile_gets += 1; return _g_currentLabels();
			"scenes": profile_gets += 1; return _g_scenes();
			"currentScene": profile_gets += 1; return _g_currentScene();
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"enabled": f_enabled = As3Rt.truthy(val); return;
			"trackAsMenu": f_trackAsMenu = As3Rt.truthy(val); return;
		super._as3_set(key, val);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"play": profile_calls += 1; m_play(); return null;
			"stop": profile_calls += 1; m_stop(); return null;
			"gotoAndPlay": profile_calls += 1; m_gotoAndPlay(args[0], args[1] if args.size() > 1 else null); return null;
			"gotoAndStop": profile_calls += 1; m_gotoAndStop(args[0], args[1] if args.size() > 1 else null); return null;
			"nextFrame": profile_calls += 1; m_nextFrame(); return null;
			"prevFrame": profile_calls += 1; m_prevFrame(); return null;
			"addFrameScript": profile_calls += 1; _add_frame_script_args(args); return null;
		return super._as3_call(method_name, args);


class As3Stage extends As3DisplayObjectContainer:
	var f_stageWidth : int = 540;
	var f_stageHeight : int = 405;
	var f_frameRate : float = 30.0;
	var f_mouseX : float = 0.0;
	var f_mouseY : float = 0.0;
	var f_align : String = "";
	var f_scaleMode : String = "showAll";
	var f_quality : String = "high";
	var f_focus : Variant = null;

	func _as3_class_name() -> String :
		return "flash.display.Stage";


class As3BitmapData extends As3Object:
	var backend : SwfBitmapBackend;
	var surface : SwfBitmapBackend.Surface;
	var domain : Variant;

	func _init(dom : Variant = null, w : int = 0, h : int = 0, transparent : bool = true, fill_color : int = 0xffffffff) -> void :
		domain = dom;
		if (dom != null) :
			backend = dom.bitmap_backend;
		if (backend != null && w > 0 && h > 0) :
			surface = backend.create_surface(w, h, transparent, fill_color);

	func _notification(what : int) -> void :
		if (what == NOTIFICATION_PREDELETE) :
			if (backend != null && surface != null) :
				backend.release_surface(surface);
			surface = null;

	func init_from_image(dom : Variant, image : Image, transparent : bool = true) -> void :
		domain = dom;
		backend = dom.bitmap_backend;
		surface = backend.create_from_image(image, transparent);

	func _as3_class_name() -> String :
		return "flash.display.BitmapData";

	func _gc_can_cycle() -> bool :
		return false;

	func _g_width() -> int : return surface.width if surface != null else 0;
	func _g_height() -> int : return surface.height if surface != null else 0;
	func _g_transparent() -> bool : return surface.transparent if surface != null else false;
	func _g_rect() -> As3Geom.As3Rectangle : return As3Geom.As3Rectangle.new(0, 0, _g_width(), _g_height());

	func _touch() -> void :
		if (domain != null) :
			domain.mark_render_dirty();

	func m_lock() -> void :
		if (surface != null) : surface.locked = true;

	func m_unlock(_change_rect : Variant = null) -> void :
		if (backend != null && surface != null && backend.unlock(surface)) :
			_touch();

	func m_dispose() -> void :
		if (backend != null && surface != null) :
			backend.release_surface(surface);
			surface = null;
			_touch();

	## Profiling scopes for the AS3-facing BitmapData API. They cover argument
	## conversion plus the backend call, so `script_usec` can exclude both.
	func _profile_begin() -> int :
		return domain.api_begin() if domain != null && domain._profile_enabled else 0;

	func _profile_end(method : String, started : int) -> void :
		if (domain != null && domain._profile_enabled) :
			domain.api_end(method, started);

	func m_fillRect(rect : Variant, color : Variant) -> void :
		if (backend == null || surface == null || !(rect is As3Geom.As3Rectangle)) : return;
		var prof : bool = domain != null && domain._profile_enabled;
		var started : int = domain.api_begin() if prof else 0;
		var r : As3Geom.As3Rectangle = rect;
		var col : int = color & 0xffffffff if color is int else As3Rt.u32(color);
		backend.fill_rect(surface, Rect2i(int(r.f_x), int(r.f_y), int(r.f_width), int(r.f_height)), col);
		if (domain != null) : domain.render_revision += 1;
		if (prof) : domain.api_end("fillRect", started);

	func m_copyPixels(src : Variant, src_rect : Variant, dst_pt : Variant,
			alpha_bmp : Variant = null, alpha_pt : Variant = null, merge_alpha : Variant = false) -> void :
		if (backend == null || surface == null || !(src is As3BitmapData)) : return;
		var src_surf : SwfBitmapBackend.Surface = src.surface;
		if (src_surf == null || !(src_rect is As3Geom.As3Rectangle) || !(dst_pt is As3Geom.As3Point)) : return;
		var prof : bool = domain != null && domain._profile_enabled;
		var started : int = domain.api_begin() if prof else 0;
		var r : As3Geom.As3Rectangle = src_rect;
		var p : As3Geom.As3Point = dst_pt;
		var merge : bool = merge_alpha if merge_alpha is bool else As3Rt.truthy(merge_alpha);
		if (alpha_bmp == null) :
			backend.copy_pixels(surface, src_surf, Rect2i(int(r.f_x), int(r.f_y), int(r.f_width), int(r.f_height)), Vector2i(int(p.f_x), int(p.f_y)), null, Vector2i.ZERO, merge);
		else :
			var a_surf : SwfBitmapBackend.Surface = alpha_bmp.surface if alpha_bmp is As3BitmapData else null;
			var a_pos : Vector2i = Vector2i(int(alpha_pt.f_x), int(alpha_pt.f_y)) if alpha_pt is As3Geom.As3Point else Vector2i.ZERO;
			backend.copy_pixels(surface, src_surf, Rect2i(int(r.f_x), int(r.f_y), int(r.f_width), int(r.f_height)), Vector2i(int(p.f_x), int(p.f_y)), a_surf, a_pos, merge);
		if (domain != null) : domain.render_revision += 1;
		if (prof) : domain.api_end("copyPixels", started);

	func m_copyChannel(src : Variant, src_rect : Variant, dst_pt : Variant, src_ch : Variant, dst_ch : Variant) -> void :
		if (backend == null || surface == null || !(src is As3BitmapData) || src.surface == null) : return;
		var sc : int = [1, 2, 4, 8].find(As3Rt.i32(src_ch));
		var dc : int = [1, 2, 4, 8].find(As3Rt.i32(dst_ch));
		if (sc < 0 || dc < 0) : return;
		var prof : bool = domain != null && domain._profile_enabled;
		var started : int = domain.api_begin() if prof else 0;
		backend.copy_channel(surface, src.surface, src_rect.to_rect2i(), Vector2i(int(dst_pt.f_x), int(dst_pt.f_y)), sc, dc);
		_touch();
		if (prof) : domain.api_end("copyChannel", started);

	func m_colorTransform(rect : Variant, ct : Variant) -> void :
		if (backend == null || surface == null || !(rect is As3Geom.As3Rectangle) || !(ct is As3Geom.As3ColorTransform)) : return;
		var prof : bool = domain != null && domain._profile_enabled;
		var started : int = domain.api_begin() if prof else 0;
		var r : As3Geom.As3Rectangle = rect;
		var c : As3Geom.As3ColorTransform = ct;
		backend.color_transform(surface, Rect2i(int(r.f_x), int(r.f_y), int(r.f_width), int(r.f_height)),
				Color(c.f_redMultiplier, c.f_greenMultiplier, c.f_blueMultiplier, c.f_alphaMultiplier),
				Color(c.f_redOffset, c.f_greenOffset, c.f_blueOffset, c.f_alphaOffset));
		if (domain != null) : domain.render_revision += 1;
		if (prof) : domain.api_end("colorTransform", started);

	func m_draw(source : Variant, matrix : Variant = null, ct : Variant = null,
			blend : Variant = null, clip_rect : Variant = null, smoothing : Variant = false) -> void :
		if (backend == null || surface == null) : return;
		var src_surf : SwfBitmapBackend.Surface = null;
		if (source is As3BitmapData) :
			src_surf = source.surface;
		elif (source is As3Bitmap && source.f_bitmapData != null) :
			src_surf = source.f_bitmapData.surface;
		if (src_surf == null) : return;
		var prof : bool = domain != null && domain._profile_enabled;
		var started : int = domain.api_begin() if prof else 0;
		var mat : Transform2D = Transform2D.IDENTITY;
		if (matrix is As3Geom.As3Matrix) :
			var m : As3Geom.As3Matrix = matrix;
			mat = Transform2D(Vector2(m.f_a, m.f_b), Vector2(m.f_c, m.f_d), Vector2(m.f_tx, m.f_ty));
		var mult : Color = Color.WHITE;
		var off : Color = Color(0.0, 0.0, 0.0, 0.0);
		if (ct is As3Geom.As3ColorTransform) :
			var c : As3Geom.As3ColorTransform = ct;
			mult = Color(c.f_redMultiplier, c.f_greenMultiplier, c.f_blueMultiplier, c.f_alphaMultiplier);
			off = Color(c.f_redOffset * 0.00392156862745098, c.f_greenOffset * 0.00392156862745098, c.f_blueOffset * 0.00392156862745098, c.f_alphaOffset * 0.00392156862745098);
		var bmode : String = "normal" if (blend == null || blend is StringName) else (blend if blend is String else As3Rt.to_str(blend));
		var clip : Variant = null;
		if (clip_rect is As3Geom.As3Rectangle) :
			var cr : As3Geom.As3Rectangle = clip_rect;
			clip = Rect2(cr.f_x, cr.f_y, cr.f_width, cr.f_height);
		var smooth : bool = smoothing if smoothing is bool else As3Rt.truthy(smoothing);
		backend.draw_bitmap(surface, src_surf, mat, mult, off, bmode, clip, smooth);
		if (domain != null) : domain.render_revision += 1;
		if (prof) : domain.api_end("draw", started);

	func m_drawWithQuality(source : Variant, matrix : Variant = null, ct : Variant = null,
			blend : Variant = null, clip_rect : Variant = null, smoothing : Variant = false, _quality : Variant = null) -> void :
		m_draw(source, matrix, ct, blend, clip_rect, smoothing);

	func m_getPixel(x : Variant, y : Variant) -> int :
		if (backend == null || surface == null) : return 0;
		var started : int = _profile_begin();
		var value : int = backend.get_pixel(surface, As3Rt.i32(x), As3Rt.i32(y), false);
		_profile_end("getPixel", started);
		return value;
	func m_getPixel32(x : Variant, y : Variant) -> int :
		if (backend == null || surface == null) : return 0;
		var started : int = _profile_begin();
		var value : int = backend.get_pixel(surface, As3Rt.i32(x), As3Rt.i32(y), true);
		_profile_end("getPixel32", started);
		return value;
	func m_setPixel(x : Variant, y : Variant, col : Variant) -> void :
		if (backend == null || surface == null) : return;
		var started : int = _profile_begin();
		backend.set_pixel(surface, As3Rt.i32(x), As3Rt.i32(y), As3Rt.u32(col), false);
		_touch();
		_profile_end("setPixel", started);
	func m_setPixel32(x : Variant, y : Variant, col : Variant) -> void :
		if (backend == null || surface == null) : return;
		var started : int = _profile_begin();
		backend.set_pixel(surface, As3Rt.i32(x), As3Rt.i32(y), As3Rt.u32(col), true);
		_touch();
		_profile_end("setPixel32", started);

	func _as3_get(key : Variant) -> Variant :
		match key :
			"width": profile_gets += 1; return surface.width if surface != null else 0;
			"height": profile_gets += 1; return surface.height if surface != null else 0;
			"transparent": profile_gets += 1; return surface.transparent if surface != null else false;
			"rect": profile_gets += 1; return _g_rect();
		return super._as3_get(key);

	func _as3_call(method_name : String, args : Array) -> Variant :
		match method_name :
			"copyPixels":
				profile_calls += 1;
				var n : int = args.size();
				m_copyPixels(
					args[0] if n > 0 else null,
					args[1] if n > 1 else null,
					args[2] if n > 2 else null,
					args[3] if n > 3 else null,
					args[4] if n > 4 else null,
					args[5] if n > 5 else false);
				return null;
			"draw":
				profile_calls += 1;
				var n : int = args.size();
				m_draw(
					args[0] if n > 0 else null,
					args[1] if n > 1 else null,
					args[2] if n > 2 else null,
					args[3] if n > 3 else null,
					args[4] if n > 4 else null,
					args[5] if n > 5 else false);
				return null;
			"fillRect":
				profile_calls += 1;
				if (args.size() >= 2) : m_fillRect(args[0], args[1]);
				return null;
			"colorTransform":
				profile_calls += 1;
				if (args.size() >= 2) : m_colorTransform(args[0], args[1]);
				return null;
			"copyChannel":
				profile_calls += 1;
				if (args.size() >= 5) : m_copyChannel(args[0], args[1], args[2], args[3], args[4]);
				return null;
			"lock":
				profile_calls += 1; m_lock(); return null;
			"unlock":
				profile_calls += 1; m_unlock(args[0] if !args.is_empty() else null); return null;
			"dispose":
				profile_calls += 1; m_dispose(); return null;
			"getPixel":
				profile_calls += 1; return m_getPixel(args[0], args[1]) if args.size() >= 2 else 0;
			"getPixel32":
				profile_calls += 1; return m_getPixel32(args[0], args[1]) if args.size() >= 2 else 0;
			"setPixel":
				profile_calls += 1; if (args.size() >= 3) : m_setPixel(args[0], args[1], args[2]);
				return null;
			"setPixel32":
				profile_calls += 1; if (args.size() >= 3) : m_setPixel32(args[0], args[1], args[2]);
				return null;
			"drawWithQuality":
				profile_calls += 1;
				var n : int = args.size();
				m_draw(
					args[0] if n > 0 else null,
					args[1] if n > 1 else null,
					args[2] if n > 2 else null,
					args[3] if n > 3 else null,
					args[4] if n > 4 else null,
					args[5] if n > 5 else false);
				return null;
		return super._as3_call(method_name, args);


class As3Bitmap extends As3DisplayObject:
	var f_bitmapData : As3BitmapData;
	var f_pixelSnapping : String = "auto";
	var f_smoothing : bool = false;

	func _init(dom : Variant = null, bd : As3BitmapData = null, snapping : String = "auto", smooth : bool = false) -> void :
		super._init(dom);
		f_bitmapData = bd;
		f_pixelSnapping = snapping;
		f_smoothing = smooth;

	func _as3_class_name() -> String :
		return "flash.display.Bitmap";

	func _g_bitmapData() -> As3BitmapData : return f_bitmapData;
	func _s_bitmapData(v : As3BitmapData) -> void :
		_gc_write(v);
		f_bitmapData = v;
		_mark_dirty();

	func _as3_get(key : Variant) -> Variant :
		match key :
			"bitmapData": profile_gets += 1; return f_bitmapData;
			"pixelSnapping": profile_gets += 1; return f_pixelSnapping;
			"smoothing": profile_gets += 1; return f_smoothing;
		return super._as3_get(key);

	func _as3_set(key : Variant, val : Variant) -> void :
		match key :
			"bitmapData": profile_sets += 1; _s_bitmapData(val); return;
			"pixelSnapping": profile_sets += 1; f_pixelSnapping = As3Rt.to_str(val); return;
			"smoothing": profile_sets += 1; f_smoothing = As3Rt.truthy(val); return;
		super._as3_set(key, val);
	func _g_width() -> float : return float(f_bitmapData._g_width()) if f_bitmapData != null else 0.0;
	func _g_height() -> float : return float(f_bitmapData._g_height()) if f_bitmapData != null else 0.0;
	func _get_bounds_rect() -> Rect2 :
		if (f_bitmapData == null || f_bitmapData.surface == null) : return Rect2();
		return Rect2(0.0, 0.0, float(f_bitmapData.surface.width), float(f_bitmapData.surface.height));

	func _hit_test_self_local(local : Vector2) -> bool :
		if (f_bitmapData == null || f_bitmapData.surface == null) :
			return false;
		return Rect2(Vector2.ZERO, Vector2(f_bitmapData.surface.width, f_bitmapData.surface.height)).has_point(local);

	func _collect_self_render(xform : Transform2D, mult : Color, add : Color, entries : Array[Dictionary]) -> void :
		if (f_bitmapData == null || f_bitmapData.surface == null || f_bitmapData.surface.disposed) :
			return;
		var tex : Texture2D = f_bitmapData.backend.get_texture(f_bitmapData.surface);
		if (tex != null) :
			var sz := Vector2(f_bitmapData.surface.width, f_bitmapData.surface.height);
			var local_r := Rect2(Vector2.ZERO, sz);
			var mat : Transform2D = xform * Transform2D(Vector2(sz.x, 0.0), Vector2(0.0, sz.y), Vector2.ZERO);
			entries.append({"texture": tex, "premultiplied": f_bitmapData.surface.transparent && tex is ViewportTexture,
				"rect": As3DisplayObject._transform_rect(xform, local_r), "matrix": mat,
				"multiply": mult, "add": add});


class As3TextFormat extends As3Object:
	var f_font : Variant = null;
	var f_size : Variant = null;
	var f_color : Variant = null;
	var f_align : Variant = null;

	func _init(font : Variant = null, size : Variant = null, color : Variant = null) -> void :
		f_font = font; f_size = size; f_color = color;

	func _as3_class_name() -> String :
		return "flash.text.TextFormat";


class As3TextField extends As3DisplayObject:
	var f_text : String = "";
	var f_width : float = 100.0;
	var f_height : float = 100.0;
	var f_textColor : int = 0;
	var f_autoSize : String = "none";
	var f_type : String = "dynamic";
	var _size : int = 12;
	var _align : String = "left";

	func _as3_class_name() -> String :
		return "flash.text.TextField";

	func _g_text() -> String : return f_text;
	func _s_text(v : Variant) -> void : f_text = As3Rt.to_str(v); _mark_dirty();
	func _g_width() -> float : return f_width;
	func _s_width(v : float) -> void : f_width = v; _mark_dirty();
	func _g_height() -> float : return f_height;
	func _s_height(v : float) -> void : f_height = v; _mark_dirty();
	func _get_bounds_rect() -> Rect2 : return Rect2(0.0, 0.0, f_width, f_height);
	func _g_textColor() -> int : return f_textColor;
	func _s_textColor(v : int) -> void : f_textColor = v; _mark_dirty();
	func _g_autoSize() -> String : return f_autoSize;
	func _s_autoSize(v : String) -> void : f_autoSize = v; _mark_dirty();

	func m_setTextFormat(fmt : Variant, _begin : int = -1, _end : int = -1) -> void :
		if (fmt is As3TextFormat) :
			if (fmt.f_size != null) : _size = clampi(int(As3Rt.num(fmt.f_size)), 1, 512);
			if (fmt.f_align != null) : _align = As3Rt.to_str(fmt.f_align);
			if (fmt.f_color != null) : f_textColor = As3Rt.i32(fmt.f_color);
			_mark_dirty();

	func _s_defaultTextFormat(fmt : Variant) -> void :
		m_setTextFormat(fmt);

	func m_appendText(t : Variant) -> void :
		f_text += As3Rt.to_str(t);
		_mark_dirty();

	func _collect_self_render(xform : Transform2D, mult : Color, _add : Color, entries : Array[Dictionary]) -> void :
		if (f_text.is_empty()) : return;
		var w : float = maxf(0.0, f_width);
		var h : float = maxf(0.0, f_height);
		if (f_autoSize != "none") :
			w = ThemeDB.fallback_font.get_string_size(f_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _size).x + 4.0;
			h = ThemeDB.fallback_font.get_height(_size) + 4.0;
		var col : Color = Color.hex(((f_textColor & 0xffffff) << 8) | 255) * mult;
		entries.append({"text": f_text, "rect": As3DisplayObject._transform_rect(xform, Rect2(Vector2.ZERO, Vector2(w, h))),
			"size": _size, "color": col, "align": _align});


class As3LoaderInfo extends As3EventDispatcher:
	var owner_loader : As3Loader;

	func _init(dom : Variant, loader : As3Loader) -> void :
		super._init(dom, self);
		owner_loader = loader;

	func _as3_class_name() -> String :
		return "flash.display.LoaderInfo";


class As3Loader extends As3DisplayObjectContainer:
	var _loader_info : As3LoaderInfo;
	var _loaded_content : As3DisplayObject;
	var _load_version : int = 0;

	func _init(dom : Variant = null) -> void :
		super._init(dom);
		_loader_info = As3LoaderInfo.new(dom, self);

	func _as3_class_name() -> String :
		return "flash.display.Loader";

	func _g_contentLoaderInfo() -> As3LoaderInfo : return _loader_info;
	func _g_content() -> As3DisplayObject : return _loaded_content;

	func m_load(request : Variant = null, _context : Variant = null) -> Variant :
		if (domain != null && request is As3Data.As3URLRequest) :
			m_unload();
			domain.queue_swf_load(self, request.f_url, _load_version);
		return null;

	func m_unload() -> Variant :
		_load_version += 1;
		if (_loaded_content != null) :
			m_removeChild(_loaded_content);
			_loaded_content = null;
		return null;

	func m_close() -> Variant :
		_load_version += 1;
		return null;


class As3URLLoader extends As3EventDispatcher:
	var f_data : Variant = null;
	var f_dataFormat : String = "text";
	var _load_version : int = 0;

	func _as3_class_name() -> String :
		return "flash.net.URLLoader";

	func m_load(request : Variant = null) -> Variant :
		if (domain != null && request is As3Data.As3URLRequest) :
			_load_version += 1;
			domain.queue_url_load(self, request.f_url, _load_version);
		return null;

	func m_close() -> Variant :
		_load_version += 1;
		return null;


class As3Sound extends As3EventDispatcher:
	var sound_data : Dictionary = {};
	var _load_version : int = 0;
	var _loading : bool = false;
	var _queued_plays : Array = [];

	func _as3_class_name() -> String :
		return "flash.media.Sound";

	func m_load(request : Variant = null, _context : Variant = null) -> Variant :
		if (domain != null && request is As3Data.As3URLRequest) :
			_load_version += 1;
			_loading = true;
			domain.queue_sound_load(self, request.f_url, _load_version);
		return null;

	func m_close() -> Variant :
		_load_version += 1;
		_cancel_queued_plays();
		return null;

	func m_play(start_ms : Variant = 0.0, loops : Variant = 0, transform : Variant = null) -> Variant :
		if (domain == null) :
			return null;
		var start : float = maxf(0.0, As3Rt.num(start_ms)) / 1000.0;
		# Match Flash & Ruffle: both loops=0 and loops=1 play the sound once.
		var plays : int = clampi(As3Rt.i32(loops), 1, 65535);
		var vol : float = clampf(transform.f_volume, 0.0, 1.0) if transform is As3Data.As3SoundTransform else 1.0;
		var pan : float = clampf(transform.f_pan, -1.0, 1.0) if transform is As3Data.As3SoundTransform else 0.0;
		if (As3Object.trace_audio) :
			print("ATRACE f=", As3Object.trace_frame, " play data=", sound_data.size(), " len=",
				sound_data.get("length", 0.0), " plays=", plays, " vol=", vol, " loading=", _loading);
		if (sound_data.is_empty()) :
			# Flash permits play() before the load starts/completes; the request
			# starts as soon as the sound is registered.
			var pending := As3Data.As3SoundChannel.new(domain, 0);
			pending.f_soundTransform = As3Data.As3SoundTransform.new(vol, pan);
			_queued_plays.append({"start": start, "plays": plays, "channel": pending});
			return pending;
		return _start_play(start, plays, vol, pan, transform);

	func _start_play(start : float, plays : int, vol : float, pan : float, _transform : Variant,
			pending : As3Data.As3SoundChannel = null) -> As3Data.As3SoundChannel :
		var duration_s : float = float(sound_data.get("length", 0.0));
		# Match Flash & Ruffle: playing at/past end of a loaded sound returns null.
		if (duration_s > 0.0 && start >= duration_s) :
			return null;
		var cid : int = domain.queue_audio_play(sound_data, start, plays, vol, pan);
		var duration_ms : float = duration_s * 1000.0;
		var channel : As3Data.As3SoundChannel = pending;
		if (channel == null) :
			channel = As3Data.As3SoundChannel.new(domain, cid);
			channel._duration_ms = duration_ms;
			channel.f_position = start * 1000.0;
			# Clone SoundTransform by value (Flash/Ruffle semantics) so mutating
			# channel.soundTransform never corrupts the caller's shared transform.
			channel.f_soundTransform = As3Data.As3SoundTransform.new(vol, pan);
			channel._last_volume = vol;
			channel._last_pan = pan;
		else :
			channel._attach(cid, duration_ms);
		domain.register_audio_channel(cid, channel);
		return channel;

	## Starts every play request that was queued while loading (call after the
	## sound data has been assigned, before dispatching `complete`).
	func _flush_queued_plays() -> void :
		_loading = false;
		var queued : Array = _queued_plays;
		_queued_plays = [];
		if (As3Object.trace_audio && !queued.is_empty()) :
			print("ATRACE flush queued=", queued.size(), " len=", sound_data.get("length", 0.0));
		for item : Dictionary in queued :
			var channel : Variant = item.channel;
			if (channel == null || channel._should_stop) :
				continue;
			var transform : Variant = channel.f_soundTransform;
			var vol : float = clampf(transform.f_volume, 0.0, 1.0) if transform is As3Data.As3SoundTransform else 1.0;
			var pan : float = clampf(transform.f_pan, -1.0, 1.0) if transform is As3Data.As3SoundTransform else 0.0;
			_start_play(item.start, item.plays, vol, pan, transform, channel);

	func _cancel_queued_plays() -> void :
		_loading = false;
		for item : Dictionary in _queued_plays :
			var channel : Variant = item.channel;
			if (channel != null) :
				channel._should_stop = true;
		_queued_plays = [];

	func _g_length() -> float :
		return float(sound_data.get("length", 0.0)) * 1000.0;

	func _g_bytesTotal() -> int :
		var stream : Variant = sound_data.get("stream");
		if (stream is AudioStreamMP3) :
			return stream.data.size();
		if (stream is AudioStreamWAV) :
			return stream.data.size();
		return 0;

	func _g_bytesLoaded() -> int :
		return _g_bytesTotal();

	func _g_isBuffering() -> bool :
		return _loading && sound_data.is_empty();


class As3SharedObject extends As3Object:
	var f_data : As3Object = As3Object.new();
	var _path : String = "";

	func _init(path : String = "") -> void :
		_path = path;

	func _as3_class_name() -> String :
		return "flash.net.SharedObject";

	func m_flush(_min_disk : int = 0) -> String :
		if (_path.is_empty()) :
			return "flushed";
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_path.get_base_dir()));
		var file : FileAccess = FileAccess.open(_path, FileAccess.WRITE);
		if (file != null) :
			file.store_string(JSON.stringify(f_data._dyn if f_data._dyn != null else {}));
		return "flushed";

	func m_setProperty(name : String, val : Variant = null) -> void :
		f_data._as3_set(name, val);
