extends SceneTree

# Use isolated Godot user data when profiling a fresh level 1-1.
var _sprite: SwfSprite2D

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Run the PvZ probe with the graphical Compatibility renderer.")
		quit(2)
		return
	var goal := 1800
	var args := OS.get_cmdline_user_args()
	if !args.is_empty() && args[0].is_valid_int():
		goal = maxi(60, int(args[0]))
	seed(278)
	root.size = Vector2i(540, 405)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_sprite = SwfSprite2D.new()
	_sprite.centered = false
	_sprite.clip_to_stage = true
	_sprite.audio_enabled = false
	_sprite.button_input_enabled = true
	_sprite.script_mode = SwfRuntime.ScriptMode.AUTO
	_sprite.swf_film = load("res://swf/pvz/pvz.swf")
	root.add_child(_sprite)
	_advance(0.0)
	var domain: As3Domain = _sprite._runtime._aot_domain
	if domain == null:
		push_error("PvZ did not start in AOT mode.")
		quit(2)
		return
	domain.set_profiling(true)
	var initial_menu := 0
	var level_ticks := 0
	var returned_ticks := 0
	var previous_state := ""
	var sweep_usec := 0
	var max_sweep_usec := 0
	var menu_requested := false
	for tick: int in range(goal + 1400):
		_advance(1.0 / _sprite.swf_film.frame_rate)
		if _sprite._runtime.script_blocked:
			push_error(_sprite.get_script_diagnostic())
			break
		var manager: As3Object = domain.document.get("f__stateManager")
		var stack: As3Data.As3Array = manager.get("f_stack")
		var state := ""
		if stack != null && !stack.elements.is_empty():
			var active: As3Object = stack.elements.back()
			state = active._as3_class_name().split(".")[-1]
		var snapshot := domain.get_profile_snapshot()
		max_sweep_usec = maxi(max_sweep_usec, int(snapshot.sweep_usec) - sweep_usec)
		sweep_usec = snapshot.sweep_usec
		if tick % 60 == 0 || state != previous_state:
			domain.set_profile_tag("state", state)
			domain.set_profile_tag("level_ticks", level_ticks)
			var window := domain.take_profile_window()
			window.merge({"tick": tick, "state": state, "level_ticks": level_ticks,
				"interval_max_sweep_usec": max_sweep_usec})
			print("SWF PvZ sample ", JSON.stringify(window))
			max_sweep_usec = 0
		previous_state = state
		match state:
			"TitleScreenState":
				if tick % 10 == 8: _click(Vector2(268, 375))
			"MainMenuState":
				if !menu_requested:
					initial_menu += 1
					if initial_menu == 88: _click(Vector2(352, 83))
				else:
					returned_ticks += 1
					if returned_ticks >= 120: break
			"PlayLevelState":
				level_ticks += 1
				if level_ticks == 10: _click(Vector2(84, 16))
				if level_ticks == 14: _click(Vector2(216, 212))
				if level_ticks >= goal && !menu_requested:
					menu_requested = true
					# Use the transition invoked by the game's confirmation dialog.
					domain._execute(manager._as3_call.bind("changeState", ["MainMenu"]))
		await RenderingServer.frame_post_draw
		await process_frame
	_sprite.free()
	quit(0 if returned_ticks >= 120 else 1)

func _advance(delta: float) -> void:
	_sprite.play()
	_sprite.advance(delta)
	_sprite.pause()

func _click(point: Vector2) -> void:
	_sprite.button_pointer(point)
	_sprite.button_pointer(point, 1)
	_sprite.button_pointer(point, 0)
