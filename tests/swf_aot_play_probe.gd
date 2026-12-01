extends SceneTree

## Temporary diagnostic: run the AOT kernel on the movie with a cached shard set,
## so iterations do not pay the full ~140 s codegen cost every time.

const AotDomain = preload("../addons/swf_player/swf_runtime/kernel/As3Domain.gd")
const CACHE := "user://kya_aot_shards.cache"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var film := load("res://swf/kya/王国保卫战.swf") as SwfFilm
	var started := Time.get_ticks_msec()
	var aot: Dictionary = {}
	if FileAccess.file_exists(CACHE) and OS.get_environment("AOT_RECOMPILE") != "1":
		var f := FileAccess.open(CACHE, FileAccess.READ)
		aot = f.get_var()
		f.close()
		print("RT cache hit ms=", Time.get_ticks_msec() - started)
	else:
		aot = SwfAotCompiler.compile_film(film, false)
		print("RT compiled status=", error_string(int(aot.get("status", FAILED))),
			" ms=", Time.get_ticks_msec() - started)
		if int(aot.get("status", FAILED)) == OK:
			var w := FileAccess.open(CACHE, FileAccess.WRITE)
			w.store_var(aot)
			w.close()
	if int(aot.get("status", FAILED)) != OK:
		print("RT compile diag=", aot.get("diagnostic", ""))
		quit(1)
		return
	film.aot_shard_sources = aot.get("shard_sources", PackedStringArray())
	film.aot_class_to_shard = aot.get("class_to_shard", {})
	film.aot_asset_stubs = aot.asset_stubs
	film.aot_format_version = SwfAotCompiler.AOT_FORMAT_VERSION

	var dom: As3Domain = AotDomain.new()
	dom.bitmap_backend.attach_host(root)
	var traces: Array[String] = []
	var status: Error = dom.start(film, func(message: String) -> void:
		traces.append(message))
	print("RT start=", error_string(status), " timed_out=", dom.timed_out,
		" has_exc=", dom.has_exc, " document=", dom.document != null,
		" ms=", Time.get_ticks_msec() - started)
	print("RT diagnostic=", dom.diagnostic.substr(0, 300))
	if dom.document != null:
		for t: String in ["Defense", "flash.display.MovieClip", "flash.display.Sprite",
				"flash.display.InteractiveObject", "flash.display.DisplayObject", "Object"]:
			print("RT is_type(", t, ")=", dom.document._as3_is_type(t))
		print("RT class_name=", dom.document._as3_class_name(), " stage=", dom.stage != null)
	quit(0)
