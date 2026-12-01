@tool
extends RefCounted;

## Generational, incremental, cycle-collecting GC for RefCounted As3Object graphs.
## - Leaf value classes (Matrix, Point, Rectangle, ColorTransform, BitmapData, primitive AOT classes)
##   bypass tracking completely and are reclaimed immediately by Godot's C++ RefCounted.
## - Minor GC scans only Young Gen + Remembered Set (completes in < 0.5 ms).
## - Long-lived survivors (e.g. ResourceManager caches) promote to Old Gen after PROMOTE_AGE minor cycles.
## - Major (Full) GC runs periodically (or on collect()) across both generations with time-sliced mark & sweep.

const UPDATE_INTERVAL : int = 30;
const ALLOCATION_INTERVAL : int = 2048;
const PROMOTE_AGE : int = 1;
const MAJOR_EVERY_N_MINORS : int = 40;
const MARK_SLICE_USEC : int = 1500;
const SWEEP_SLICE_USEC : int = 800;
const TOP_CLASS_COUNT : int = 8;
const TOP_CLASS_SAMPLE_LIMIT : int = 20000;

const PHASE_IDLE : int = 0;
const PHASE_MARK : int = 1;
const PHASE_SWEEP : int = 2;

# Object IDs are non-owning and don't allocate a WeakRef for every temporary.
var profile_enabled : bool = false;
var mark_usec : int = 0;
var sweep_usec : int = 0;
var sweep_count : int = 0;
var minor_count : int = 0;
var major_count : int = 0;
var reclaimed_rc : int = 0;
var last_survivors : int = 0;
var last_unlinked : int = 0;
var total_allocations : int = 0;
# Survivor histogram from the last sweep: [[class_name, estimated_count], ...].
var top_classes : Array = [];
var top_classes_stride : int = 1;

# Young generation list (named _objects for backward compatibility with existing tests/tools).
var _objects := PackedInt64Array();
var _old := PackedInt64Array();
var _old_set : Dictionary = {};       # instance_id -> true
var _age : Dictionary = {};           # young instance_id -> minor survival count
var _remembered : Dictionary = {};    # old instance_id -> true (mutated to reference young)
var _remembered_young : Dictionary = {}; # young instance_id -> true (written into untyped container)

var _sweep_objects := PackedInt64Array();
var _sweep_survivors := PackedInt64Array();
var _sweep_old_survivors := PackedInt64Array();
var _sweep_index : int = 0;
var _sweep_unlinked : int = 0;
var _sweep_reclaimed : int = 0;
var _fields : Dictionary = {};
var _updates : int = 0;
var _allocations : int = 0;
var _minors_since_major : int = 0;
var _full_cycle : bool = false;
var _phase : int = PHASE_IDLE;
var _marking : bool :
	get: return _phase == PHASE_MARK;
	set(v):
		_phase = PHASE_MARK if v else PHASE_IDLE;
		if (v) : _full_cycle = true;
var _marked : Dictionary = {};
var _work : Array[int] = [];
var _weak_tables : Array[As3Data.As3Dictionary] = [];
var _containers : Array = [];
var _scan_hit_young : bool = false;
var _roots_scanned : bool = false;

func track(object : As3Object) -> void :
	_objects.append(object.get_instance_id());
	_allocations += 1;
	total_allocations += 1;

func registered_count() -> int :
	return _objects.size() + _old.size() + (_sweep_objects.size() - _sweep_index) + _sweep_survivors.size() + _sweep_old_survivors.size();

func young_count() -> int :
	return _objects.size();

func old_count() -> int :
	return _old.size();

func is_marking() -> bool :
	return _phase == PHASE_MARK;

func needs_write_barrier() -> bool :
	return _phase == PHASE_MARK || !_old_set.is_empty();

func write_barrier(owner : As3Object, value : Variant) -> void :
	if (_phase == PHASE_MARK) :
		if (owner == null || _marked.has(owner.get_instance_id()) || (!_full_cycle && _old_set.has(owner.get_instance_id()))) :
			_visit(value);
	if (!_old_set.is_empty()) :
		if (owner != null) :
			var oid : int = owner.get_instance_id();
			if (_old_set.has(oid)) :
				_remembered[oid] = true;
		elif (value is As3Object) :
			var vid : int = value.get_instance_id();
			if (!_old_set.has(vid)) :
				_remembered_young[vid] = true;

func update(roots : Array) -> void :
	if (_phase == PHASE_SWEEP) :
		_sweep_step(Time.get_ticks_usec() + SWEEP_SLICE_USEC);
		return;
	if (_phase == PHASE_IDLE) :
		_updates += 1;
		if (_updates < UPDATE_INTERVAL && _allocations < ALLOCATION_INTERVAL) :
			return;
		_full_cycle = _minors_since_major >= MAJOR_EVERY_N_MINORS;
		_phase = PHASE_MARK;
	_step(roots, Time.get_ticks_usec() + MARK_SLICE_USEC);

func collect(roots : Array) -> void :
	if (_phase == PHASE_SWEEP) :
		_sweep_step(0);
	_reset();
	_full_cycle = true;
	_phase = PHASE_MARK;
	_step(roots, 0);

func _step(roots : Array, deadline : int) -> void :
	var started : int = Time.get_ticks_usec() if profile_enabled else 0;
	# Host roots (stage, pending loads, input state, etc.) can change between slices.
	_visit(roots);
	if (!_roots_scanned) :
		_roots_scanned = true;
		if (!_full_cycle) :
			# In Minor GC, scan remembered old-gen objects ONCE per cycle.
			var next_rem : Dictionary = {};
			for oid : int in _remembered :
				var old_obj := instance_from_id(oid) as As3Object;
				if (old_obj != null) :
					_scan_hit_young = false;
					_scan(old_obj);
					if (_scan_hit_young) :
						next_rem[oid] = true;
			_remembered = next_rem;
			for yid : int in _remembered_young :
				if (!_old_set.has(yid) && is_instance_id_valid(yid)) :
					if (!_marked.has(yid)) :
						_marked[yid] = true;
						_work.append(yid);
	var processed : int = 0;
	while true :
		while !_work.is_empty() :
			var object := instance_from_id(_work.pop_back()) as As3Object;
			if (object != null) :
				_scan(object);
			processed += 1;
			if (deadline != 0 && (processed & 31) == 0 && Time.get_ticks_usec() >= deadline) :
				if (profile_enabled) : mark_usec += Time.get_ticks_usec() - started;
				return;
		# A weak key's value may keep another table's key alive. Resolve the
		# conditional edges to a fixed point before removing any entries.
		for table : As3Data.As3Dictionary in _weak_tables :
			for id : int in table._weak_refs :
				if (_weak_key_is_live(table._weak_refs[id])) :
					_visit(table.entries.get(id));
		if (_work.is_empty()) :
			break;
	if (profile_enabled) : mark_usec += Time.get_ticks_usec() - started;
	_begin_sweep(deadline);

func _scan(object : As3Object) -> void :
	if (object is As3Data.As3Dictionary && object.weak_keys) :
		_weak_tables.append(object);
		for key : Variant in object.entries :
			if (!object._weak_refs.has(key)) :
				_visit(object.entries[key]);
		_visit(object._dyn);
		return;
	for field : StringName in _reference_fields(object) :
		_visit(object.get(field));

func _begin_sweep(deadline : int) -> void :
	var started : int = Time.get_ticks_usec() if profile_enabled else 0;
	for table : As3Data.As3Dictionary in _weak_tables :
		for id : int in table._weak_refs.keys() :
			if (!_weak_key_is_live(table._weak_refs[id])) :
				table.entries.erase(id);
				table._weak_refs.erase(id);
	_weak_tables.clear();

	# Snapshot the generation(s) being swept; new allocations during incremental sweep
	# land in a fresh _objects array and are automatically preserved as young survivors.
	if (_full_cycle) :
		_sweep_objects = _objects;
		if (!_old.is_empty()) :
			_sweep_objects.append_array(_old);
		_objects = PackedInt64Array();
		_old = PackedInt64Array();
		_old_set.clear();
		_remembered.clear();
		_remembered_young.clear();
	else :
		_sweep_objects = _objects;
		_objects = PackedInt64Array();
	_sweep_survivors = PackedInt64Array();
	_sweep_old_survivors = PackedInt64Array();
	_sweep_index = 0;
	_sweep_unlinked = 0;
	_sweep_reclaimed = 0;
	_phase = PHASE_SWEEP;
	if (profile_enabled) :
		sweep_usec += Time.get_ticks_usec() - started;
	if (deadline == 0) :
		_sweep_step(0);
	else :
		_sweep_step(Time.get_ticks_usec() + SWEEP_SLICE_USEC);

func _sweep_step(deadline : int) -> void :
	var started : int = Time.get_ticks_usec() if profile_enabled else 0;
	var total : int = _sweep_objects.size();
	var processed : int = 0;
	var full : bool = _full_cycle;
	while _sweep_index < total :
		var id : int = _sweep_objects[_sweep_index];
		_sweep_index += 1;
		if (_marked.has(id)) :
			if (is_instance_id_valid(id)) :
				if (full) :
					# Survivors of a full cycle stay in old gen (if aged) or young gen
					var age_v : int = int(_age.get(id, PROMOTE_AGE));
					if (age_v >= PROMOTE_AGE) :
						_sweep_old_survivors.append(id);
						_old_set[id] = true;
						_age.erase(id);
					else :
						_age[id] = age_v + 1;
						_sweep_survivors.append(id);
				else :
					var age_v : int = int(_age.get(id, 0)) + 1;
					if (age_v >= PROMOTE_AGE) :
						_old.append(id);
						_old_set[id] = true;
						_age.erase(id);
					else :
						_age[id] = age_v;
						_sweep_survivors.append(id);
			else :
				_age.erase(id);
				_sweep_reclaimed += 1;
		else :
			_age.erase(id);
			var object := instance_from_id(id) as As3Object;
			if (object != null) :
				_unlink(object);
				_sweep_unlinked += 1;
			else :
				_sweep_reclaimed += 1;
		processed += 1;
		if (deadline != 0 && (processed & 255) == 0 && Time.get_ticks_usec() >= deadline) :
			if (profile_enabled) :
				sweep_usec += Time.get_ticks_usec() - started;
			return;

	# Sweep finished: merge any objects allocated during the incremental sweep.
	if (!_objects.is_empty()) :
		_sweep_survivors.append_array(_objects);
	_objects = _sweep_survivors;
	if (full) :
		_old = _sweep_old_survivors;
		_minors_since_major = 0;
		major_count += 1;
	else :
		_minors_since_major += 1;
		minor_count += 1;
	reclaimed_rc += _sweep_reclaimed;
	var final_unlinked : int = _sweep_unlinked;
	var total_live : int = _objects.size() + _old.size();
	_reset();
	_updates = 0;
	_allocations = 0;
	if (profile_enabled) :
		sweep_usec += Time.get_ticks_usec() - started;
		sweep_count += 1;
		last_survivors = total_live;
		last_unlinked = final_unlinked;
		if (full) :
			var all_live := PackedInt64Array();
			all_live.append_array(_old);
			all_live.append_array(_objects);
			_update_top_classes(all_live);

## Builds an approximate survivor class histogram for leak diagnosis.
func _update_top_classes(survivors : PackedInt64Array) -> void :
	top_classes_stride = maxi(1, ceili(float(survivors.size()) / float(TOP_CLASS_SAMPLE_LIMIT)));
	var counts : Dictionary = {};
	for index : int in range(0, survivors.size(), top_classes_stride) :
		var object := instance_from_id(survivors[index]) as As3Object;
		if (object == null) :
			continue;
		var cls_name : String = object._as3_class_name();
		counts[cls_name] = counts.get(cls_name, 0) + top_classes_stride;
	var entries : Array = [];
	for cls_name : String in counts :
		entries.append([cls_name, counts[cls_name]]);
	entries.sort_custom(func(a : Array, b : Array) -> bool :
		return a[1] > b[1] if a[1] != b[1] else a[0] < b[0]);
	top_classes = entries.slice(0, TOP_CLASS_COUNT);

func _reset() -> void :
	_phase = PHASE_IDLE;
	_full_cycle = false;
	_roots_scanned = false;
	_marked.clear();
	_work.clear();
	_weak_tables.clear();
	_sweep_objects = PackedInt64Array();
	_sweep_survivors = PackedInt64Array();
	_sweep_old_survivors = PackedInt64Array();
	_sweep_index = 0;
	_sweep_unlinked = 0;
	_sweep_reclaimed = 0;

func _reference_fields(object : As3Object) -> Array[StringName] :
	var id : int = object.get_script().get_instance_id();
	if (!_fields.has(id)) :
		var fields : Array[StringName] = [];
		for property : Dictionary in object.get_property_list() :
			if ((property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0 &&
					property.type in [TYPE_NIL, TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY, TYPE_CALLABLE]) :
				fields.append(property.name);
		_fields[id] = fields;
	return _fields[id];

func _visit(value : Variant) -> void :
	match typeof(value) :
		TYPE_OBJECT :
			if (is_instance_valid(value) && value is As3Object) :
				var id : int = value.get_instance_id();
				if (!_full_cycle && _old_set.has(id)) :
					return; # Old-gen objects are assumed live during Minor GC.
				_scan_hit_young = true;
				if (!_marked.has(id)) :
					_marked[id] = true;
					_work.append(id);
		TYPE_CALLABLE :
			var callable : Callable = value;
			if (callable.is_custom()) :
				_visit(callable.get_object());
				_visit(callable.get_bound_arguments());
		TYPE_ARRAY, TYPE_DICTIONARY :
			if (value.is_empty()) :
				return;
			for ancestor : Variant in _containers :
				if (is_same(value, ancestor)) :
					return;
			_containers.append(value);
			if (value is Array) :
				for element : Variant in value :
					_visit(element);
			else :
				for key : Variant in value :
					_visit(key);
					_visit(value[key]);
			_containers.pop_back();

func _weak_key_is_live(reference : WeakRef) -> bool :
	var key : Variant = reference.get_ref();
	if (key == null) :
		return false;
	if (!(key is As3Object)) :
		return true;
	var id : int = key.get_instance_id();
	return _marked.has(id) || (!_full_cycle && _old_set.has(id));

func _unlink(object : As3Object) -> void :
	for field : StringName in _reference_fields(object) :
		var value : Variant = object.get(field);
		if (is_instance_valid(value) if typeof(value) == TYPE_OBJECT else false) :
			if (value is As3Object) :
				object.set(field, null);
		elif (value is Callable) :
			object.set(field, Callable());
		elif (value is Array || value is Dictionary) :
			# Replace the member rather than clearing a container that can be shared.
			var empty : Variant = value.duplicate();
			empty.clear();
			object.set(field, empty);
