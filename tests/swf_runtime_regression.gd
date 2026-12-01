extends SceneTree

const ABC = preload("../addons/swf_player/swf_runtime/avm2/SwfAbc.gd")

var _failures: int = 0
var _trace: Array[String] = []
var _script_errors: Array[int] = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_check_demo_movies()
	_check_display_list()
	_check_weak_keys()
	_check_bitmap_data()
	await _check_avm2()
	await _check_script_display()
	_check_script_loader()
	await _check_imported_symbol()
	await _check_button_and_nine_slice()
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

func _check(condition: bool, label: String) -> void:
	if !condition:
		_failures += 1
		printerr("FAIL ", label)
