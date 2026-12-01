extends SceneTree

const ABC = preload("../addons/swf_player/swf_runtime/avm2/SwfAbc.gd")
const AotCodegen = preload("../addons/swf_player/swf_aot/SwfAotCodegen.gd")
const AudioPlayback = preload("../addons/swf_player/swf_renderer/SwfAudioPlayback.gd")
const Reader = preload("../addons/swf_player/swf_phaser/SwfReader.gd")
const SoundCodec = preload("../addons/swf_player/swf_phaser/SwfSound.gd")

class Listener extends As3Object:
	var calls := 0

	func m_receive(_event: Variant) -> void:
		calls += 1

var _failures: int = 0
var _trace: Array[String] = []
var _script_errors: Array[int] = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	# The suite must stay quiet even when the developer's shell exports the profiler.
	OS.unset_environment("SWF_AOT_PROFILE")
	_check_demo_movies()
	_check_display_list()
	_check_weak_keys()
	_check_bitmap_data()
	_check_aot_primitive_coercion()
	_check_profile_instrumentation()
	await _check_audio_mix()
	_check_audio_lifecycle()
	_check_adpcm_truncation()
	var collected_ids := _check_aot_collection()
	_check(!is_instance_id_valid(collected_ids[0]) && !is_instance_id_valid(collected_ids[1]),
		"AOT shutdown breaks unreachable listener cycles")
	_check_aot_mark_barrier()
	await _check_aot_bitmap_composition()
	await _check_avm2()
	await _check_script_display()
	_check_script_loader()
	await _check_imported_symbol()
	await _check_button_and_nine_slice()
	_check_p0_runtime()
	if OS.get_environment("SWF_TEST_PVZ_DIR") != "":
		_check_pvz(OS.get_environment("SWF_TEST_PVZ_DIR"))
	if OS.get_environment("SWF_TEST_RUFFLE_DIR") != "":
		_check_ruffle(OS.get_environment("SWF_TEST_RUFFLE_DIR"))
	print("SWF runtime regression: ", "PASS" if _failures == 0 else "FAIL")
	quit(0 if _failures == 0 else 1)

func _check_demo_movies() -> void:
	var count: int = 0
	for file: String in DirAccess.get_files_at("res://swf"):
		if !file.ends_with(".swf"):
			continue
		count += 1
		var film := load("res://swf/" + file) as SwfFilm
		_check(film != null, "import " + file)
		if film == null:
			continue
		var first := SwfSprite2D.new()
		var second := SwfSprite2D.new()
		first.swf_film = film
		second.swf_film = film
		root.add_child(first)
		root.add_child(second)
		first.seek(0.5)
		_check(first.get_animation_library() != null && second.timeline_time == 0, "independent " + file)
		_check(first._runtime._avm1 == null && first._runtime._avm2 == null, "VM-free " + file)
		first.free()
		second.free()
	_check(count > 0, "demo movies were discovered")

func _check_display_list() -> void:
	var list = SwfRuntime.DisplayList.new()
	var commands: Array = [
		{"frame": 0, "tag": 26, "depth": 1, "properties": {"character": 7}, "move": false},
		{"frame": 1, "tag": 26, "depth": 1, "properties": {"visible": false}, "move": true},
		{"frame": 2, "tag": 28, "depth": 1, "character": 0},
		{"frame": 2, "tag": 26, "depth": 1, "properties": {"character": 7}, "move": false},
	]
	var first: int = list.apply(commands, 0, {})[1].instance_id
	var moved: Dictionary = list.apply(commands, 1, {})[1]
	_check(moved.instance_id == first && !moved.visible, "move preserves object identity")
	var replaced: Dictionary = list.apply(commands, 2, {})[1]
	_check(replaced.instance_id != first && replaced.visible, "same-frame remove and replace creates a new identity")

func _check_weak_keys() -> void:
	var vm = SwfRuntime.Avm2.new()
	var detached: Dictionary = {}
	var retained: Dictionary = {}
	vm.display.attach(detached)
	vm.display.attach(retained)
	var weak: Dictionary = {"dictionary_entries": {
		Vector2i(1, detached.display_id): 123,
		Vector2i(1, retained.display_id): 456,
	}, "weak_keys": true}
	vm.globals.table = weak
	vm.globals.rooted = {"display_ref": retained.display_id}
	vm._collect_display_objects()
	_check(vm.display.node(detached.display_id).is_empty()
		&& !weak.dictionary_entries.has(Vector2i(1, detached.display_id)), "weak keys release unreachable display handles")
	_check(!vm.display.node(retained.display_id).is_empty()
		&& weak.dictionary_entries.has(Vector2i(1, retained.display_id)), "strong root keeps weak entry live")

func _check_bitmap_data() -> void:
	var vm = SwfRuntime.Avm2.new()
	var data: Dictionary = {}
	_check(vm._bitmap_data(data, [20, 10, true, 0xff0000ff]) == OK, "BitmapData creation")
	_check(vm._bitmap_method(data, "getPixel32", [0, 0]).get("value") == 0xff0000ff, "ARGB fill")
	_check(vm._bitmap_method(data, "setPixel32", [0, 0, 0x80ff0000]).status == OK, "BitmapData setPixel32")
	_check(vm._bitmap_method(data, "getPixel32", [0, 0]).get("value") == 0x80ff0000, "ARGB pixel round trip")
	var document: Dictionary = {}
	vm._document = document
	vm.display.attach(document)
	var bitmap: Dictionary = {"bitmap_ref": data.object_id}
	vm.display.attach(bitmap)
	vm.display.add_child(document, bitmap)
	vm._collect_display_objects()
	var commands: Array = vm.render_commands()
	_check(commands.size() == 1 && commands[0].texture != null && commands[0].rect.size == Vector2(20, 10),
		"attached Bitmap keeps its BitmapData live and supplies a Godot texture")
	vm._bitmap_method(data, "dispose", [])
	_check(vm.render_commands().is_empty(), "disposed BitmapData leaves the display list")

func _check_aot_primitive_coercion() -> void:
	var abc := ABC.new()
	abc.strings.append_array(["int", "Number"])
	abc.names.append_array([{"name": 1}, {"name": 2}])
	abc.methods.append_array([
		{"parameters": [1], "return_type": 2},
		{"parameters": [2], "return_type": 1},
	])
	for index: int in range(2):
		# getlocal1, returnvalue. AVM2 coerces at method boundaries even when
		# the compiler omitted a conversion instruction in the body.
		abc.bodies[index] = {"stack": 1, "locals": 2, "code": PackedByteArray([0xd1, 0x48]), "exceptions": []}
	var generator := AotCodegen.new()
	var lines := PackedStringArray(["extends As3Object", "class Fixture extends As3Object:"])
	generator._append_slot_decl(abc, "grid", {"type": "int"}, lines)
	generator._emit_dispatch_overrides(abc, {"grid": {"type": "int"}}, {}, {}, {}, {}, "Fixture", false, lines)
	generator._emit_method(abc, 0, "m_parameter", false, false, {}, lines, "\t")
	generator._emit_method(abc, 1, "m_result", false, false, {}, lines, "\t")
	var script := GDScript.new()
	script.source_code = "\n".join(lines)
	var status := script.reload()
	_check(status == OK, "AOT integer coercion fixture compiles")
	if status != OK:
		return
	var fixture: As3Object = script.get_script_constant_map().Fixture.new()
	var parameter: Variant = fixture._as3_call("parameter", [7.75])
	var result: Variant = fixture._as3_call("result", [-7.75])
	fixture._as3_set("grid", 0x100000001)
	_check(parameter is float && parameter == 7.0, "AOT coerces the declared integer parameter before the body")
	_check(result is int && result == -7, "AOT coerces the declared integer result")
	_check(fixture._as3_get("grid") == 1, "AOT integer slots wrap to 32 bits")

func _check_aot_collection() -> Array[int]:
	var domain := As3Domain.new()
	var dispatcher: As3Display.As3EventDispatcher = domain.construct_builtin("flash.events.EventDispatcher", [])
	var table: As3Data.As3Dictionary = domain.construct_builtin("flash.utils.Dictionary", [true])
	var strong_id: int = domain._execute(func() -> int:
		var listener := Listener.new()
		listener._as3_set("dispatcher", dispatcher)
		dispatcher.m_addEventListener("tick", listener._as3_get("receive"))
		return listener.get_instance_id()
	)
	var weak_id: int = domain._execute(func() -> int:
		var listener := Listener.new()
		var cycle := As3Data.As3Array.new([listener])
		listener._as3_set("cycle", cycle)
		table._as3_set(listener, cycle)
		dispatcher.m_addEventListener("weak", listener._as3_get("receive"), false, 0, true)
		return listener.get_instance_id()
	)
	domain._gc.collect([dispatcher, table])
	_check(!is_instance_id_valid(weak_id) && table._as3_enum_keys().is_empty(), "AOT collects a cyclic weak dictionary key and value")
	_check(!dispatcher.m_hasEventListener("weak"), "AOT weak listeners do not keep their receiver alive")
	dispatcher.m_dispatchEvent(As3Display.As3Event.new("tick"))
	_check(is_instance_id_valid(strong_id) && instance_from_id(strong_id).calls == 1, "AOT traces and dispatches a strong method listener")
	var dispatcher_id := dispatcher.get_instance_id()
	dispatcher = null
	domain.shutdown()
	return [strong_id, dispatcher_id]

func _check_aot_mark_barrier() -> void:
	var domain := As3Domain.new()
	var owner: As3Data.As3Array = domain.construct_builtin("Array", [])
	domain._gc._marking = true
	domain._gc._visit(owner)
	domain._gc._scan(instance_from_id(domain._gc._work.pop_back()))
	var id: int = domain._execute(func() -> int:
		var attached := As3Object.new()
		attached._as3_set("self", attached)
		owner.m_push(attached)
		return attached.get_instance_id()
	)
	domain._gc._step([owner], 0)
	_check(is_instance_id_valid(id) && owner.elements[0]._as3_get("self") == owner.elements[0],
		"AOT traces an edge added after its owner was scanned")
	owner.elements.clear()
	domain._gc.collect([owner])
	_check(!is_instance_id_valid(id), "AOT can collect the detached cycle on its next pass")
	domain.shutdown()

func _check_aot_bitmap_composition() -> void:
	var backend := SwfBitmapRenderingServerBackend.new()
	backend.attach_host(root)
	var source := backend.create_surface(4, 4, true, 0xffff0000)
	var buffer := backend.create_surface(24, 12, false, 0xff0000ff)
	var screen := backend.create_surface(24, 12, false, 0xffffffff)
	var tint := Color(1, 1, 1, 0.5)
	var zero := Color(0, 0, 0, 0)
	backend.draw_bitmap(buffer, source, Transform2D(0, Vector2(3.25, 2.25)), tint, zero, "normal", Rect2(4.75, 2, 8, 8), false)
	backend.fill_rect(source, Rect2i(0, 0, 4, 4), 0xff00ff00)
	backend.draw_bitmap(buffer, source, Transform2D(0, Vector2(12, 2)), tint, zero, "normal", null, false)
	backend.copy_pixels(screen, buffer, Rect2i(0, 0, 24, 12), Vector2i.ZERO)
	if DisplayServer.get_name() != "headless":
		_check(backend.get_texture(screen) is ViewportTexture, "AOT GPU back buffer copies to presentation texture")
		await RenderingServer.frame_post_draw
		await process_frame
	var image := backend.sync_cpu(screen)
	_check(image.get_pixel(4, 3).is_equal_approx(Color.BLUE), "AOT fractional clip excludes the previous pixel")
	_check(image.get_pixel(5, 3).r > 0.49 && image.get_pixel(5, 3).g == 0, "AOT draw preserves the sampled source before a later fill")
	_check(image.get_pixel(12, 3).g > 0.49 && image.get_pixel(12, 3).r == 0, "AOT draw samples the new source after fill")
	backend.draw_bitmap(buffer, source, Transform2D(PI / 2, Vector2(20, 2)), tint, zero, "normal", null, false)
	var immediate := backend.sync_cpu(buffer)
	_check(immediate.get_pixel(18, 3).g > 0.49 && immediate.get_pixel(12, 3).g > 0.49,
		"AOT immediate read sees a pending rotated draw and retained pixels")
	backend.release_all()

func _check_profile_instrumentation() -> void:
	# Disabled profiling must not touch the bitmap counters at all.
	var backend := SwfBitmapRenderingServerBackend.new()
	backend.attach_host(root)
	var target := backend.create_surface(8, 8, false, 0xff000000)
	var source := backend.create_surface(4, 4, true, 0xffff0000)
	var idle := backend.get_profile_snapshot()
	backend.fill_rect(target, Rect2i(0, 0, 4, 4), 0xffffffff)
	backend.draw_bitmap(target, source, Transform2D(0, Vector2(2, 2)), Color.WHITE,
		Color(0, 0, 0, 0), "normal", null, false)
	backend.get_pixel(target, 1, 1, false)
	var still_idle := backend.get_profile_snapshot()
	_check(int(still_idle.cpu_ops) == int(idle.cpu_ops) && int(still_idle.cpu_usec) == int(idle.cpu_usec),
		"disabled profiling leaves bitmap counters untouched")

	backend.set_profiling(true)
	backend.color_transform(target, Rect2i(0, 0, 8, 8), Color.WHITE, Color(0, 0, 0, 0))
	backend.get_pixel(target, 1, 1, true)
	var active := backend.get_profile_snapshot()
	_check(int(active.cpu_ops) >= 2, "profiling attributes bitmap CPU operations")
	backend.release_all()

	# Nothing is measured or printed until profiling is explicitly enabled.
	var dormant := As3Domain.new()
	var dormant_snapshot := dormant.get_profile_snapshot()
	_check(int(dormant_snapshot.avm_usec) == 0 && int(dormant_snapshot.bitmap.cpu_ops) == 0 &&
		dormant_snapshot.gc_top.is_empty(), "profiling stays dormant until enabled")
	dormant.shutdown()

	var domain := As3Domain.new()
	domain.set_profiling(true)
	domain.set_profile_tag("state", "first")
	var first := domain.take_profile_window()
	_check(first.per_update.has("script_usec") && first.per_update.has("api_usec") &&
		first.per_update.has("api_overhead") && first.now.has("gc_top") && first.now.has("host"),
		"profile window exposes derived fields")
	_check(first.has("set_top") && first.has("api_split") &&
		first.api_split.has("bitmap") && first.api_split.per_update.has("submit_usec"),
		"profile window exposes set hotspots and api breakdown")
	var bitmap_data := As3Display.As3BitmapData.new(domain, 4, 4, true, 0xffffffff)
	bitmap_data.m_fillRect(As3Geom.As3Rectangle.new(0, 0, 2, 2), 0xff00ff00)
	bitmap_data.m_getPixel(0, 0)
	domain.bitmap_backend.create_surface(2, 2, true, 0xffffffff)
	var dynamic_before := int(domain.get_profile_snapshot().dynamic.get)
	var keeper := As3Object.new()
	domain.track_object(keeper)
	keeper._as3_get("missing")
	keeper._as3_set("hot_slot", 1)
	_check(int(domain.get_profile_snapshot().dynamic.get) > dynamic_before,
		"dynamic property access is counted")
	_check(As3Object.profile_set_sites.has("Object.hot_slot"),
		"dynamic set hotspots are attributed by class.field")
	for _step : int in range(3) :
		domain.finish_update()
	domain.set_profile_tag("state", "second")
	var second := domain.take_profile_window()
	_check(int(second.updates) == 3, "profile window counts host updates: %d" % int(second.updates))
	_check(second.tags.get("state", "") == "second", "profile window carries diagnostic tags")
	_check(int(second.bitmap.cpu_ops) >= 1, "profile window reports bitmap deltas")
	_check(int(second.api_usec) > 0 && second.api.has("fillRect"),
		"profile window attributes AS3 BitmapData calls: " + str(second.api))
	_check(int(second.api_overhead) >= 0 && int(second.api_overhead) <= int(second.api_usec),
		"API overhead is bounded by the AS3-facing API time")
	_check(int(second.allocations) >= 1, "allocation counter advances")

	domain._gc.collect([keeper])
	_check(domain._gc.top_classes.size() == 1 && domain._gc.top_classes[0][0] == "Object",
		"GC reports survivor classes: " + str(domain._gc.top_classes))
	_check(int(domain._gc.top_classes_stride) == 1, "GC does not stride-sample a small survivor set")

	domain.run_frame(0, func(_message : String) -> void : pass)
	var snapshot := domain.get_profile_snapshot()
	_check(int(snapshot.script_usec) >= 0 && int(snapshot.script_usec) <= int(snapshot.avm_usec),
		"script time stays inside the measured frame window")
	_check(snapshot.host.has("frame_targets") && snapshot.host.has("class_statics"),
		"profile snapshot reports host scale")
	_check(int(snapshot.api_usec) > 0 && snapshot.api.has("fillRect"),
		"AS3 BitmapData calls are attributed")
	domain.shutdown()
	_check(domain.profile_tags.is_empty(), "shutdown clears profile tags")

func _check_audio_mix() -> void:
	var domain := As3Domain.new()
	var channel := As3Data.As3SoundChannel.new(domain, 7)
	channel._s_soundTransform(As3Data.As3SoundTransform.new(0.25, 0.5))
	var commands: Array[Dictionary] = domain.take_audio_commands()
	_check(commands.size() == 1 && commands[0].get("transform", false) &&
		is_equal_approx(float(commands[0].volume), 0.25) && is_equal_approx(float(commands[0].pan), 0.5),
		"SoundChannel volume changes reach the audio queue")
	channel._s_soundTransform(As3Data.As3SoundTransform.new(0.75, -0.25))
	commands = domain.take_audio_commands()
	_check(commands.size() == 1 && is_equal_approx(float(commands[0].volume), 0.75),
		"per-frame channel volume updates are coalesced")
	var channel_id: int = domain.queue_audio_play({"stream": null, "length": 1.0, "delay": 0.0}, 0.0, 1, 0.5, -0.5)
	commands = domain.take_audio_commands()
	_check(commands.size() == 1 && int(commands[0].channel) == channel_id &&
		is_equal_approx(float(commands[0].pan), -0.5), "Sound.play carries its pan into the audio queue")

	var owner_node := Node.new()
	root.add_child(owner_node)
	var playback := AudioPlayback.new(owner_node)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	wav.stereo = false
	wav.data = PackedByteArray()
	wav.data.resize(22050 * 2)
	playback.event(1, {"stream": wav, "length": 1.0, "delay": 0.0}, {"volume": 0.0, "loops": 1, "channel": 42},
		"", 1.0, &"Master")
	playback.set_volume(1, 0.8, 0.0)
	_check(playback.voices.size() == 1 && is_equal_approx(playback.voices[0].player.volume_linear, 0.8),
		"SoundChannel volume reaches the audio player")
	_check(playback.positions().has(42), "voice positions are keyed by SoundChannel id")
	playback.voices[0]["end"] = -2.0
	playback.update(1.0)
	var finished: Array[int] = playback.take_finished()
	_check(finished.size() == 1 && finished[0] == 42, "finished voices report the SoundChannel id")
	playback.clear()
	playback.event(2, {"stream": wav, "length": 1.0, "delay": 0.0}, {"volume": 1.0, "loops": 1},
		"", 1.0, &"Master")
	playback.pause(true)
	_check(playback.voices.is_empty(), "pausing drops one-shot SFX instead of replaying them on resume")
	playback.event(3, {"stream": wav, "length": 1.0, "delay": 0.0}, {"volume": 1.0, "loops": 3},
		"", 1.0, &"Master")
	playback.pause(true)
	_check(playback.voices.size() == 1 && playback.voices[0].player.stream_paused,
		"pausing keeps looping music")
	playback.pause(false)
	_check(!playback.voices[0].player.stream_paused, "resuming unpauses looping music")
	playback.clear()
	owner_node.queue_free()
	await process_frame
	domain.shutdown()

func _check_audio_lifecycle() -> void:
	var domain := As3Domain.new()

	# play() before the load completes must queue until data arrives (Ruffle QueuedPlay).
	var sound := As3Display.As3Sound.new(domain)
	sound._loading = true
	var channel: As3Data.As3SoundChannel = sound.m_play(0, 0, null)
	_check(channel != null && channel.channel_id == 0 && sound._queued_plays.size() == 1,
		"Sound.play before load returns a pending SoundChannel")
	sound.sound_data = {"stream": null, "length": 2.0, "delay": 0.0}
	sound._flush_queued_plays()
	var commands: Array[Dictionary] = domain.take_audio_commands()
	var play := commands[0] if !commands.is_empty() else {}
	_check(int(channel.channel_id) > 0 && int(play.get("channel", 0)) == int(channel.channel_id) &&
		domain._audio_channels.has(channel.channel_id), "queued play starts when the sound loads")
	_check(is_equal_approx(sound._g_length(), 2000.0), "Sound.length reports the loaded duration")

	# stop() before the load completes must cancel the queued play.
	var stopped_sound := As3Display.As3Sound.new(domain)
	stopped_sound._loading = true
	var stopped_channel: As3Data.As3SoundChannel = stopped_sound.m_play(0, 0, null)
	stopped_channel.m_stop()
	stopped_sound.sound_data = {"stream": null, "length": 1.0, "delay": 0.0}
	stopped_sound._flush_queued_plays()
	_check(domain.take_audio_commands().is_empty(), "stopping a pending channel cancels its play")

	# soundTransform set before load is applied when the instance starts.
	var transformed_sound := As3Display.As3Sound.new(domain)
	transformed_sound._loading = true
	var transform := As3Data.As3SoundTransform.new(0.5, -0.5)
	var transformed_channel: As3Data.As3SoundChannel = transformed_sound.m_play(0, 0, transform)
	transformed_sound.sound_data = {"stream": null, "length": 1.0, "delay": 0.0}
	transformed_sound._flush_queued_plays()
	commands = domain.take_audio_commands()
	var transform_command: Dictionary = {}
	for command: Dictionary in commands:
		if command.get("transform", false):
			transform_command = command
	_check(is_equal_approx(float(transform_command.get("volume", -1.0)), 0.5) &&
		is_equal_approx(float(transform_command.get("pan", 0.0)), -0.5),
		"pending SoundChannel volume/pan are applied on start")

	# Natural end dispatches soundComplete and caches the final position.
	var completed_sound := As3Display.As3Sound.new(domain)
	completed_sound.sound_data = {"stream": null, "length": 2.0, "delay": 0.0}
	var completed: As3Data.As3SoundChannel = completed_sound.m_play(0, 0, null)
	domain.take_audio_commands()
	var complete_events := [0]
	completed.m_addEventListener("soundComplete", func(_event: Variant) -> void: complete_events[0] += 1)
	domain.report_audio_state({completed.channel_id: 1999.0}, [completed.channel_id])
	_check(complete_events[0] == 1 && is_equal_approx(completed.f_position, 2000.0),
		"soundComplete fires once with the final position")
	_check(!domain._audio_channels.has(completed.channel_id), "completed channels unregister")
	domain.shutdown()

func _check_adpcm_truncation() -> void:
	# Some encoders truncate an ADPCM tail at a byte boundary, so the declared
	# sample count exceeds the encoded data. The decoder must keep the complete
	# samples instead of failing the whole DefineSound tag.
	var payload := PackedByteArray([0, 0])
	payload.append(0x1a) # ADPCM, 22050 Hz, mono
	payload.append_array(PackedByteArray([5, 0, 0, 0])) # declares 5 samples
	payload.append_array(PackedByteArray([0x80, 0x00, 0x00, 0x00])) # room for 3
	var reader := Reader.new(payload)
	reader.u16()
	var sound: Dictionary = SoundCodec.decode(reader)
	_check(!reader.failed, "truncated ADPCM does not fail the tag")
	var stream: AudioStreamWAV = sound.get("stream")
	_check(stream != null && stream.data.size() == 6,
		"truncated ADPCM keeps the complete samples: " + str(sound))

func _check_avm2() -> void:
	var canvas := SwfPlayerCanvas.new()
	canvas.autoplay = false
	canvas.size = Vector2(640, 480)
	root.add_child(canvas)
	canvas.script_trace.connect(func(message: String) -> void: _trace.append(message))
	canvas.script_failed.connect(func(error: int, _frame: int) -> void: _script_errors.append(error))
	var bytes := _trace_movie()
	_check(canvas.load_swf_bytes(bytes, "res://swf/in_memory.swf") == OK, "load in-memory SWF")
	_check(canvas.read_relative_swf("bitmap_rendering.swf") is SwfFilm, "resolve a relative imported SWF")
	_check(canvas.read_relative_swf("missing.swf") is int, "missing dependency returns an error")
	canvas.play()
	canvas._sprite.advance(0.0)
	canvas._sprite.advance(0.0)
	canvas.pause()
	_check(_trace == ["hello AVM2"] && _script_errors.is_empty(), "execute ABC once: " + str(_trace) + " " + canvas.get_script_diagnostic())
	canvas.script_mode = SwfRuntime.ScriptMode.OFF
	_check(canvas._sprite._runtime._avm2 == null, "release AVM2 when scripts are disabled")
	canvas.script_mode = SwfRuntime.ScriptMode.AUTO
	canvas.play()
	canvas._sprite.advance(0.0)
	canvas.pause()
	_check(_trace == ["hello AVM2", "hello AVM2"], "VM reinitializes from startup")
	await process_frame
	canvas.free()

func _check_script_display() -> void:
	var canvas := SwfPlayerCanvas.new()
	canvas.autoplay = false
	canvas.size = Vector2(640, 480)
	root.add_child(canvas)
	# One document class constructs a Sprite, draws a red rectangle, and moves it on click.
	var abc := ("10002e00028080fc0700000c04546573740d666c6173682e646973706c61790653707269746508677261706869637309" +
		"626567696e46696c6c08647261775265637407656e6446696c6c086164644368696c6405636c69636b10616464457665" +
		"6e744c697374656e657201780316001602000a07010107020307010407010507010607010707010807010a07010b0400" +
		"00000000000000000000000000000000010102000001000200010001010401000400060200020ad030d0600258006801" +
		"470000010602000234d030d0490060024200d5d166032d014f0401d16603240024002414240a4f0504d166034f0600d0" +
		"d14f0701d12c0940034f0802470000020602000201470000030602000206d024196109470000").hex_decode()
	_check(canvas.load_swf_bytes(_movie(abc, "Test")) == OK, "display SWF loads")
	canvas.play()
	canvas._sprite.advance(0.0)
	canvas.pause()
	await process_frame
	var entries: Array = canvas._sprite._script_render_entries()
	_check(entries.size() == 1 && entries[0].bounds == Rect2(0, 0, 20, 10),
		"script draws its rectangle: " + canvas.get_script_diagnostic())
	var pointer := InputEventMouseButton.new()
	pointer.button_index = MOUSE_BUTTON_LEFT
	pointer.position = canvas._sprite.transform * Vector2(5, 5)
	pointer.pressed = true
	canvas._gui_input(pointer)
	pointer.pressed = false
	canvas._gui_input(pointer)
	entries = canvas._sprite._script_render_entries()
	_check(entries.size() == 1 && entries[0].bounds == Rect2(25, 0, 20, 10),
		"click changes script-driven position: " + canvas.get_script_diagnostic())
	canvas.free()

func _check_script_loader() -> void:
	var canvas := SwfPlayerCanvas.new()
	canvas.autoplay = false
	root.add_child(canvas)
	# A document class queues Loader.load(URLRequest(...)) and traces from its COMPLETE handler.
	var abc := ("10002e000000000e04546573740d666c6173682e646973706c617906537072697465064c6f6164657209666c6173682e" +
		"6e65740a55524c5265717565737411636f6e74656e744c6f61646572496e666f08636f6d706c65746510616464457665" +
		"6e744c697374656e6572146269746d61705f72656e646572696e672e737766046c6f6164057472616365066c6f616465" +
		"6404160016021605000907010107020307020407030607010707010907010b07010c0400000000000000000000000000" +
		"00000000010102000001000200010001010401000400060200020ad030d060025800680147000001060200021fd030d0" +
		"490060034200d5d166052c0840034f0602d160042c0a42014f07014700000206020002014700000306020002085d082c" +
		"0d4f0801470000").hex_decode()
	var actual: Array[String] = []
	canvas.script_trace.connect(func(value: String) -> void: actual.append(value))
	_check(canvas.load_swf_bytes(_movie(abc, "Test"), "res://swf/in_memory.swf") == OK, "loader SWF imports")
	canvas.play()
	canvas._sprite.advance(0.0)
	_check(actual.is_empty(), "Loader completion is deferred")
	canvas._sprite.advance(0.0)
	_check(actual == ["loaded"], "relative SWF load completes: " + canvas.get_script_diagnostic())
	canvas.free()

func _check_imported_symbol() -> void:
	var relative := "swf_runtime_assets_%d_%d.swf" % [OS.get_process_id(), Time.get_ticks_usec()]
	var target := "user://" + relative
	var bitmap := Image.create_empty(20, 10, false, Image.FORMAT_RGBA8)
	bitmap.fill(Color.BLUE)
	var payload := PackedByteArray([1, 0])
	payload.append_array(bitmap.save_png_to_buffer())
	var child := FileAccess.open(target, FileAccess.WRITE)
	_check(child != null, "temporary imported-symbol sample can be written")
	if child == null:
		return
	child.store_buffer(_swf(_header() + _tag(21, payload)
		+ _tag(56, PackedByteArray([1, 0, 1, 0]) + "image".to_utf8_buffer() + PackedByteArray([0]))
		+ _tag(1, PackedByteArray()) + _tag(0, PackedByteArray())))
	child.close()
	var import_data := relative.to_utf8_buffer() + PackedByteArray([0, 1, 0, 1, 0, 1, 0])
	import_data.append_array("image".to_utf8_buffer())
	import_data.append(0)
	var bytes := _swf(_header() + _tag(71, import_data) + _tag(26, PackedByteArray([2, 1, 0, 1, 0]))
		+ _tag(1, PackedByteArray()) + _tag(0, PackedByteArray()))
	var canvas := SwfPlayerCanvas.new()
	canvas.autoplay = false
	canvas.size = Vector2(640, 480)
	root.add_child(canvas)
	_check(canvas.load_swf_bytes(bytes, "user://importing_movie.swf") == OK, "ImportAssets2 parses")
	var local_bitmap := Image.create_empty(3, 3, false, Image.FORMAT_RGBA8)
	canvas.swf_film.images[1] = ImageTexture.create_from_image(local_bitmap)
	await process_frame
	var sprite := canvas._sprite
	var entries: Array = sprite._collect_timeline(canvas.swf_film.get_clip(), 0, 0, Transform2D.IDENTITY,
		Color.WHITE, Color.TRANSPARENT, false, 0)
	_check(entries.size() == 1 && entries[0].bounds.size == Vector2(20, 10)
		&& entries[0].assets.film.source_path == target, "imported symbol and bitmap IDs use source scope")
	canvas.free()
	DirAccess.remove_absolute(target)

func _check_button_and_nine_slice() -> void:
	var image := Image.create_empty(20, 10, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var bitmap := PackedByteArray([1, 0]) + image.save_png_to_buffer()
	var action := PackedByteArray([0x96, 9, 0, 0]) + "clicked".to_utf8_buffer() + PackedByteArray([0, 0x26, 0])
	var button := PackedByteArray([2, 0, 15, 1, 0, 1, 0, 0, 0]) + action
	var movie := _swf(_header() + _tag(21, bitmap) + _tag(7, button)
		+ _tag(26, PackedByteArray([2, 1, 0, 2, 0])) + _tag(1, PackedByteArray()) + _tag(0, PackedByteArray()))
	var canvas := SwfPlayerCanvas.new()
	canvas.autoplay = false
	canvas.size = Vector2(640, 480)
	root.add_child(canvas)
	var traces: Array[String] = []
	canvas.script_trace.connect(func(value: String) -> void: traces.append(value))
	_check(canvas.load_swf_bytes(movie) == OK, "AVM1 button movie loads")
	var film := canvas.swf_film
	_check(film.buttons[2].size() == 4 && film.button_release_actions.has(2), "all button states imported")
	film.scaling_grids[2] = Rect2(5, 2, 10, 6)
	var timeline = SwfRuntime.Timeline.new()
	timeline.place(1, {"character": 2, "matrix": Transform2D(Vector2(2, 0), Vector2(0, 2), Vector2.ZERO)}, false)
	timeline.show_frame()
	film.animation_library.add_animation(&"main", timeline.animation(12, "main", 1))
	await process_frame
	await process_frame
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = canvas._sprite.transform * Vector2(38, 19)
	event.pressed = true
	canvas._gui_input(event)
	event.pressed = false
	canvas._gui_input(event)
	_check(traces == ["clicked"], "scaled corner hits and button release executes AVM1: " + str([traces, canvas._sprite._button_hits.size(), canvas._sprite._button_over, film.stage_rect]))
	canvas.input_enabled = false
	event.pressed = true
	canvas._gui_input(event)
	event.pressed = false
	canvas._gui_input(event)
	_check(traces == ["clicked"], "disabling input suppresses the release action")
	canvas.free()

func _check_pvz(directory: String) -> void:
	var canvas := SwfPlayerCanvas.new()
	var status: Error = canvas.load_swf(directory.path_join("pvz.swf"))
	_check(status == OK, "PVZ main movie parses")
	if status == OK:
		_check(canvas.swf_film.symbol_classes.has("com.popcap.flash.games.pvz.PVZFlash"), "PVZ document class")
		var dependency: Variant = canvas.read_relative_swf("resources.swf")
		_check(dependency is SwfFilm, "PVZ companion resolves against origin")
		if dependency is SwfFilm:
			_check(dependency.images.size() > 0 && dependency.sounds.size() > 0, "PVZ companion assets")
		var film: SwfFilm = canvas.swf_film
		for index: int in range(film.abc_blocks.size()):
			var decoded: Variant = ABC.from_swf_tag(film.abc_tag_codes[index], film.abc_blocks[index])
			_check(decoded is ABC, "PVZ main ABC parses: " + str(decoded) if decoded is int else "PVZ main ABC")
			if decoded is ABC:
				print("PVZ ABC: %d classes, %d method bodies" % [decoded.classes.size(), decoded.bodies.size()])
		canvas.autoplay = false
		root.add_child(canvas)
		var failures: Array[String] = []
		canvas.script_failed.connect(func(error: int, frame: int) -> void:
			failures.append("frame %d: %s | %s" % [frame, error_string(error), canvas.get_script_diagnostic()]))
		canvas.play()
		var tick_count := 120
		var override := OS.get_environment("SWF_TEST_PVZ_TICKS")
		if override.is_valid_int():
			tick_count = maxi(1, int(override))
		var started := Time.get_ticks_msec()
		var slowest := 0
		var click := OS.get_environment("SWF_TEST_PVZ_CLICK").split(",", false)
		for tick: int in range(tick_count):
			var frame_started := Time.get_ticks_msec()
			if click.size() == 3 && tick == int(click[0]):
				var pointer_position := Vector2(float(click[1]), float(click[2]))
				canvas._sprite.button_pointer(pointer_position, -1)
				canvas._sprite.button_pointer(pointer_position, 1)
				canvas._sprite.button_pointer(pointer_position, 0)
			canvas._sprite.advance(1.0 / 30.0)
			slowest = maxi(slowest, Time.get_ticks_msec() - frame_started)
			if !failures.is_empty():
				break
		print("PVZ probe time: %d ms, slowest tick: %d ms" % [Time.get_ticks_msec() - started, slowest])
		if failures.is_empty():
			print("PVZ startup: %d ticks without a runtime error" % tick_count)
		else:
			print("PVZ runtime: ", failures[0])
		if OS.get_environment("SWF_TEST_PVZ_STRICT") == "1":
			_check(failures.is_empty(), "PVZ startup tick probe must complete without a runtime error")
		var capture := OS.get_environment("SWF_TEST_PVZ_CAPTURE")
		if !capture.is_empty():
			var vm = canvas._sprite._runtime._avm2
			if vm != null:
				var display_buffer: Dictionary = {}
				for id: int in vm.display.attached_ids(vm._document):
					var node: Dictionary = vm.display.node(id)
					if node.has("bitmap_ref"):
						var data: Dictionary = vm._objects.get(node.bitmap_ref, {})
						var image: Image = data.get("image")
						if image != null:
							print("PVZ display bitmap ", image.get_size(), " at ", node.position, " | ", node.properties if node.has("properties") else {})
						if image != null && (display_buffer.is_empty() || image.get_width() > display_buffer.image.get_width()):
							display_buffer = {"image": image}
				if !display_buffer.is_empty():
					_check(display_buffer.image.save_png(capture) == OK, "PVZ framebuffer capture")
				print("PVZ declared stage: ", canvas.swf_film.stage_rect)
	canvas.free()

func _check_ruffle(directory: String) -> void:
	var canvas := SwfPlayerCanvas.new()
	canvas.autoplay = false
	root.add_child(canvas)
	var actual: Array[String] = []
	canvas.script_trace.connect(func(value: String) -> void: actual.append(value))
	for name: String in ["hello_world", "trace"]:
		actual.clear()
		var source := directory.path_join("tests/tests/swfs/avm2/" + name)
		_check(canvas.load_swf(source.path_join("test.swf")) == OK, "Ruffle sample imports: " + name)
		canvas.play()
		canvas._sprite.advance(0.0)
		canvas.pause()
		var expected := FileAccess.get_file_as_string(source.path_join("output.txt")).replace("\r\n", "\n")
		_check("\n".join(actual) + "\n" == expected, name + ": " + canvas.get_script_diagnostic()
			+ " actual " + str(actual))
	canvas.free()

func _trace_movie() -> PackedByteArray:
	# ABC 46.16 with one script method. Its bytecode performs trace("hello AVM2").
	var abc := "10002e00000000030574726163650a68656c6c6f2041564d32"
	# There are two explicit strings, an empty package, and one qualified name.
	abc += "0216000002070101010000000000000100000100020100010ad0305d012c024f0101470000"
	return _movie(abc.hex_decode())

func _movie(abc: PackedByteArray, class_name_path: String = "") -> PackedByteArray:
	var body := _header()
	body.append_array(_tag(69, PackedByteArray([8, 0, 0, 0])))
	var payload := PackedByteArray([0, 0, 0, 0, 0])
	payload.append_array(abc)
	body.append_array(_tag(82, payload))
	if !class_name_path.is_empty():
		var symbols := PackedByteArray([1, 0, 0, 0])
		symbols.append_array(class_name_path.to_utf8_buffer())
		symbols.append(0)
		body.append_array(_tag(76, symbols))
	body.append_array(_tag(1, PackedByteArray()))
	body.append_array(_tag(0, PackedByteArray()))
	return _swf(body)

func _header() -> PackedByteArray:
	return PackedByteArray([0x78, 0, 6, 0x40, 0, 0, 0x12, 0xc0, 0, 0, 12, 1, 0])

func _swf(body: PackedByteArray) -> PackedByteArray:
	var file := PackedByteArray([70, 87, 83, 10, 0, 0, 0, 0])
	file.encode_u32(4, 8 + body.size())
	file.append_array(body)
	return file

func _tag(code: int, payload: PackedByteArray) -> PackedByteArray:
	var header := PackedByteArray()
	header.resize(2 if payload.size() < 63 else 6)
	header.encode_u16(0, (code << 6) | mini(63, payload.size()))
	if header.size() == 6:
		header.encode_u32(2, payload.size())
	header.append_array(payload)
	return header

func _check_p0_runtime() -> void:
	var dom := As3Domain.new()
	dom.stage = As3Display.As3Stage.new(dom)
	dom.stage.f_frameRate = 30.0
	var root_mc := As3Display.As3MovieClip.new(dom)
	dom.document = root_mc
	dom.stage.m_addChild(root_mc)

	# 1. Filters (all 8 GPU filters + DisplacementMapFilter)
	var ds: As3Geom.As3DropShadowFilter = dom.construct_builtin("flash.filters.DropShadowFilter", [6.0, 90.0, 0x112233, 0.5, 8.0, 8.0, 1.5, 2])
	var bv: As3Geom.As3BevelFilter = dom.construct_builtin("flash.filters.BevelFilter", [4.0, 45.0])
	var cm: As3Geom.As3ColorMatrixFilter = dom.construct_builtin("flash.filters.ColorMatrixFilter", [As3Data.As3Array.new([2,0,0,0,0, 0,1,0,0,0, 0,0,1,0,0, 0,0,0,1,0], false, true)])
	var cv: As3Geom.As3ConvolutionFilter = dom.construct_builtin("flash.filters.ConvolutionFilter", [3, 3, As3Data.As3Array.new([0,-1,0, -1,5,-1, 0,-1,0], false, true)])
	var gg: As3Geom.As3GradientGlowFilter = dom.construct_builtin("flash.filters.GradientGlowFilter", [4.0, 45.0, As3Data.As3Array.new([0xff0000, 0x00ff00], false, true), As3Data.As3Array.new([1.0, 0.5], false, true), As3Data.As3Array.new([0, 255], false, true)])
	var gb: As3Geom.As3GradientBevelFilter = dom.construct_builtin("flash.filters.GradientBevelFilter", [4.0, 45.0, As3Data.As3Array.new([0x000000, 0xffffff], false, true), As3Data.As3Array.new([1.0, 1.0], false, true), As3Data.As3Array.new([0, 255], false, true)])
	var dm: As3Geom.As3DisplacementMapFilter = dom.construct_builtin("flash.filters.DisplacementMapFilter", [])
	_check(ds.to_render_filter().type == 0 && bv.to_render_filter().type == 3 && cm.to_render_filter().type == 6, "P0 filter render dicts (DropShadow/Bevel/ColorMatrix)")
	_check(cv.to_render_filter().type == 5 && gg.to_render_filter().type == 4 && gb.to_render_filter().type == 7, "P0 filter render dicts (Convolution/GradientGlow/GradientBevel)")
	_check(ds._as3_is_type("flash.filters.BitmapFilter") && dm.m_clone()._as3_class_name() == "flash.filters.DisplacementMapFilter", "P0 BitmapFilter hierarchy & clone")

	# 2. DisplayObject 2D Transform, Transform object, BlendMode, mask, scrollRect, hitTest, localToGlobal
	var parent_sp := As3Display.As3Sprite.new(dom)
	parent_sp._s_x(100.0)
	parent_sp._s_y(50.0)
	parent_sp._s_scaleX(2.0)
	parent_sp._s_scaleY(2.0)
	parent_sp._s_rotation(90.0)
	parent_sp._s_blendMode("add")
	parent_sp._s_filters(As3Data.As3Array.new([ds, cm], false, true))
	root_mc.m_addChild(parent_sp)
	var g_pt: As3Geom.As3Point = parent_sp.m_localToGlobal(As3Geom.As3Point.new(10.0, 0.0))
	_check(is_equal_approx(g_pt.f_x, 100.0) && is_equal_approx(g_pt.f_y, 70.0), "P0 DisplayObject scale+rotation localToGlobal")
	var back_pt: As3Geom.As3Point = parent_sp.m_globalToLocal(g_pt)
	_check(is_equal_approx(back_pt.f_x, 10.0) && is_equal_approx(back_pt.f_y, 0.0), "P0 DisplayObject globalToLocal round-trip")
	var xform: As3Geom.As3Transform = parent_sp._g_transform()
	var ct := As3Geom.As3ColorTransform.new(0.5, 0.5, 0.5, 0.75, 10, 20, 30, 0)
	xform._s_colorTransform(ct)
	_check(is_equal_approx(parent_sp._g_alpha(), 0.75) && is_equal_approx(xform._g_concatenatedColorTransform().f_redOffset, 10.0), "P0 Transform colorTransform sync")

	# 3. Graphics, Shape, SimpleButton, MovieClip
	var shp := As3Display.As3Shape.new(dom)
	var g: As3Display.As3Graphics = shp._g_graphics()
	g.m_beginFill(0xff0000, 1.0)
	g.m_drawCircle(20.0, 20.0, 10.0)
	g.m_endFill()
	g.m_lineStyle(2.0, 0x00ff00, 1.0)
	g.m_moveTo(0.0, 0.0)
	g.m_curveTo(10.0, 20.0, 30.0, 0.0)
	root_mc.m_addChild(shp)
	_check(shp.m_hitTestPoint(20.0, 20.0, true) && !shp.m_hitTestPoint(2.0, 20.0, true), "P0 Graphics circle hitTestPoint shapeFlag")
	var mask_shp := As3Display.As3Shape.new(dom)
	mask_shp._g_graphics().m_beginFill(0xffffff, 1.0)
	mask_shp._g_graphics().m_drawRect(0.0, 0.0, 25.0, 25.0)
	mask_shp._g_graphics().m_endFill()
	root_mc.m_addChild(mask_shp)
	shp._s_mask(mask_shp)
	var cmds: Array[Dictionary] = dom.render_commands()
	_check(!cmds.is_empty(), "P0 Graphics + mask produces render commands")

	var up_s := As3Display.As3Shape.new(dom)
	up_s._g_graphics().m_beginFill(0x0000ff, 1.0)
	up_s._g_graphics().m_drawRect(0.0, 0.0, 30.0, 20.0)
	up_s._g_graphics().m_endFill()
	var btn := As3Display.As3SimpleButton.new(dom, up_s, up_s, up_s, up_s)
	btn._s_x(200.0)
	root_mc.m_addChild(btn)
	_check(btn._button_state == "up", "P0 SimpleButton initial state")
	dom.pointer(Vector2(210.0, 10.0), -1, func(_s: String): pass)
	_check(btn._button_state == "over", "P0 SimpleButton hover state")
	dom.pointer(Vector2(210.0, 10.0), 1, func(_s: String): pass)
	_check(btn._button_state == "down", "P0 SimpleButton down state")

	var mc := As3Display.As3MovieClip.new(dom)
	mc.configure_timeline(5, {"intro": 1, "loop": 3})
	var script_hits: Array[int] = []
	mc.m_addFrameScript(2, func(): script_hits.append(mc.f_currentFrame))
	mc.m_gotoAndStop("loop")
	_check(mc.f_currentFrame == 3 && !mc.f_isPlaying && mc._g_currentLabel() == "loop" && script_hits == [3], "P0 MovieClip gotoAndStop label & frame script")
	mc.m_play()
	mc.advance_timeline()
	_check(mc.f_currentFrame == 4 && mc._g_currentLabel() == "loop", "P0 MovieClip play & advance_timeline")

	# 4. 3-phase Events (Capture -> Target -> Bubble) + Priority + stopPropagation + Timer + setTimeout
	var order: Array[String] = []
	var box := As3Display.As3Sprite.new(dom)
	var child := As3Display.As3Sprite.new(dom)
	child.f_name = "inner"
	box.m_addChild(child)
	root_mc.m_addChild(box)
	_check(box.m_getChildByName("inner") == child && box.m_contains(child), "P0 DisplayObjectContainer getChildByName & contains")
	box.m_addEventListener("ping", func(e: As3Display.As3Event): order.append("cap:" + str(e.f_eventPhase)), true, 0)
	child.m_addEventListener("ping", func(e: As3Display.As3Event): order.append("t_low:" + str(e.f_eventPhase)), false, 1)
	child.m_addEventListener("ping", func(e: As3Display.As3Event): order.append("t_hi:" + str(e.f_eventPhase)), false, 10)
	box.m_addEventListener("ping", func(e: As3Display.As3Event): order.append("bub:" + str(e.f_eventPhase)), false, 0)
	child.m_dispatchEvent(As3Display.As3Event.new("ping", true, true))
	_check(order == ["cap:1", "t_hi:2", "t_low:2", "bub:3"], "P0 Event 3-phase capture/target/bubble & priority")

	var timer_ticks: Array[String] = []
	var timer := As3Display.As3Timer.new(dom, 30.0, 2)
	timer.m_addEventListener("timer", func(_e): timer_ticks.append("t"))
	timer.m_addEventListener("timerComplete", func(_e): timer_ticks.append("done"))
	timer.m_start()
	var timeout_fired: Array[int] = []
	dom.set_timeout(func(): timeout_fired.append(1), 50.0)
	dom.run_frame(0, func(_s: String): pass)
	dom.run_frame(1, func(_s: String): pass)
	_check(timer_ticks == ["t", "t", "done"] && timeout_fired == [1], "P0 Timer & setTimeout firing")
	dom.stage.f_frameRate = 1000.0
	var vms_before: int = dom.virtual_ms
	dom.run_frame(2, func(_s: String): pass)
	_check(dom.virtual_ms - vms_before >= 30, "P0 virtual_ms follows film tick rate even when stage.frameRate=1000")

	# 5. Date, JSON, Capabilities, ApplicationDomain, SoundMixer, ByteArray endian/write/read
	var parsed: Variant = As3Data.As3JSON.s_parse("{\"a\":1,\"b\":[true,\"ok\"]}")
	_check(parsed is As3Object && As3Rt.getp(parsed, "a") == 1, "P0 JSON.parse")
	var json_str: String = As3Data.As3JSON.s_stringify(parsed)
	_check(json_str.contains("\"a\":1") && json_str.contains("\"ok\""), "P0 JSON.stringify")
	var utc_ms: float = As3Data.As3Date.s_UTC([2025, 0, 1, 0, 0, 0, 0])
	var dt := As3Data.As3Date.new([utc_ms])
	_check(dt._as3_call("getUTCFullYear", []) == 2025 && dt._as3_call("getUTCMonth", []) == 0, "P0 Date UTC round-trip")
	_check(str(As3Data.As3Capabilities.get_prop("version")).contains("32,0,0,465"), "P0 Capabilities.version")
	var ba := As3Data.As3ByteArray.new()
	ba._as3_set("endian", "littleEndian")
	ba.m_writeShort(0x1234)
	ba.m_writeInt(-42)
	ba.m_writeFloat(3.5)
	ba.m_writeDouble(6.25)
	ba.m_writeUTF("flash")
	ba.f_position = 0
	_check(ba.m_readUnsignedShort() == 0x1234 && ba.m_readInt() == -42 && is_equal_approx(ba.m_readFloat(), 3.5) && is_equal_approx(ba.m_readDouble(), 6.25) && ba.m_readUTF() == "flash", "P0 ByteArray littleEndian write/read round-trip")
	_check(is_equal_approx(As3Geom.As3Point.s_distance(As3Geom.As3Point.new(0, 0), As3Geom.As3Point.new(3, 4)), 5.0), "P0 Point.distance")
	dom.shutdown()


func _check(condition: bool, label: String) -> void:
	if !condition:
		_failures += 1
		printerr("FAIL ", label)
