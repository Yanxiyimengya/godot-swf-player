extends SceneTree

## Reports which builtin classes a movie's ABC references but the AVM2
## interpreter cannot resolve. Run it to size the native-coverage gap:
##   godot --headless --path . --script res://tests/swf_avm2_coverage.gd -- <swf>

const ABC = preload("../addons/swf_player/swf_runtime/avm2/SwfAbc.gd")
const Avm2 = preload("../addons/swf_player/swf_runtime/avm2/SwfAvm2.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var path: String = args[0] if args.size() > 0 else "res://swf/kya/王国保卫战.swf"
	var film := load(path) as SwfFilm
	if film == null:
		print("coverage: cannot load ", path)
		quit(1)
		return
	var provided: Dictionary = {}
	for name: String in Avm2.ROOT_CLASSES:
		provided[name] = true
	var missing: Dictionary = {}
	var present: Dictionary = {}
	for index: int in range(film.abc_blocks.size()):
		var abc: Variant = ABC.from_swf_tag(film.abc_tag_codes[index], film.abc_blocks[index])
		if not (abc is ABC):
			continue
		for i: int in range(1, abc.names.size()):
			# Runtime-qualified multinames carry no package information.
			if int(abc.names[i].get("set", 0)) != 0:
				continue
			var qname: String = abc.qualified_name(i)
			if not (qname.begins_with("flash.") or qname.begins_with("__AS3__.")):
				continue
			# Properties are lowercase; classes are capitalised.
			var local: String = qname.get_slice(".", qname.get_slice_count(".") - 1)
			if local.is_empty() or local[0] != local[0].to_upper() or local[0] == local[0].to_lower():
				continue
			if provided.has(qname):
				present[qname] = true
			else:
				missing[qname] = int(missing.get(qname, 0)) + 1
	var names: Array = missing.keys()
	names.sort()
	print("coverage: provided=%d referenced=%d missing=%d" % [
		provided.size(), present.size() + missing.size(), missing.size()])
	for name: String in names:
		print("coverage: MISSING %s (%d refs)" % [name, missing[name]])
	quit(0)
