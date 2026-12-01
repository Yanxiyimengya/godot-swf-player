extends SceneTree

## Interactive PvZ profiler: opens the movie in a window, forwards mouse and
## keyboard to the SWF, and emits the SWF_AOT_PROFILE dump while you play.
##
##   godot --path . -s tests/pvz_play_profile.gd
##   godot --path . -s tests/pvz_play_profile.gd -- 900          # quit after 900 frames
##   godot --path . -s tests/pvz_play_profile.gd -- spam 1800    # auto-plant/collect load
##
## Click the window once so keyboard input has focus, then play normally. Every
## 120 host updates the AOT domain prints one profile window (about every 2-6s);
## a compact per-second line prints every 60 frames.

var _canvas: SwfPlayerCanvas
var _domain: As3Domain
var _frame_limit: int = 0
var _frames: int = 0
var _spam: bool = false
var _spam_tick: int = 0
var _state: String = ""

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	for arg : String in OS.get_cmdline_user_args():
		if arg == "spam":
			_spam = true
		elif arg.is_valid_int():
			_frame_limit = maxi(1, int(arg))
	var film := load("res://swf/pvz/pvz.swf") as SwfFilm
	if film == null:
		push_error("PvZ profile: cannot load res://swf/pvz/pvz.swf")
		quit(2)
		return
	root.size = Vector2i(1080, 810)
	DisplayServer.window_set_title("PvZ interactive profile")
	root.close_requested.connect(func() -> void: quit(0))
	_canvas = SwfPlayerCanvas.new()
	_canvas.swf_film = film
	_canvas.autoplay = true
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(_canvas)
	print("PvZ profile: click the window, plant and fight; a profile window prints every 120 updates.")

	var waited := 0
	while _domain == null && waited < 600:
		await process_frame
		waited += 1
		_domain = _canvas._sprite._runtime._aot_domain
	if _domain == null:
		push_error("PvZ profile: the movie did not start an AOT domain")
		quit(2)
		return
	# The script owns the switch so the command works without exporting an env var.
	_domain.set_profiling(true)
	_domain._profile_log = true

	while true:
		await process_frame
		_frames += 1
		if _frames % 30 == 0:
			_refresh_state_tag()
		if _spam:
			_spam_step()
		if _frames % 60 == 0:
			_print_sample()
		if _frame_limit > 0 && _frames >= _frame_limit:
			quit(0)
			return

func _click(point : Vector2) -> void:
	if _canvas == null || _canvas._sprite == null:
		return
	_canvas._sprite.button_pointer(point, -1)
	_canvas._sprite.button_pointer(point, 1)
	_canvas._sprite.button_pointer(point, 0)

## Drives the game through its own UI to build a heavy board without a player:
## enters the level, sweeps the lawn for sun, and plants on a rotating grid.
func _spam_step() -> void:
	_spam_tick += 1
	match _state:
		"TitleScreenState":
			if _spam_tick % 20 == 0:
				_click(Vector2(268, 375))
		"MainMenuState":
			if _spam_tick % 20 == 0:
				_click(Vector2(352, 83))
		"PlayLevelState":
			if _spam_tick % 10 == 0:
				for row : int in range(5):
					for column : int in range(9):
						_click(Vector2(84 + column * 48, 78 + row * 58))
			var planting : int = floori(_spam_tick / 90.0)
			if _spam_tick % 90 == 0:
				_click(Vector2(84 + (planting % 2) * 50, 16))
				_click(Vector2(84 + (planting * 48) % 432, 78 + (planting * 58) % 232))

func _print_sample() -> void:
	if _domain == null:
		return
	var window := _domain.take_profile_window()
	var per: Dictionary = window.get("per_update", {})
	var now: Dictionary = window.get("now", {})
	var dynamic: Dictionary = window.get("dynamic", {})
	print("PvZ sample %df state=%s fps=%d script=%.1fms api=%.1fms overhead=%.1fms quads=%d mark=%.1fms alloc=%d dyn=%d/%d/%d" % [
		_frames, str(_domain.profile_tags.get("state", "?")), int(now.get("fps", 0)),
		int(per.get("script_usec", 0)) / 1000.0, int(per.get("api_usec", 0)) / 1000.0,
		int(per.get("api_overhead", 0)) / 1000.0, int(per.get("quads", 0)),
		int(per.get("mark_usec", 0)) / 1000.0, int(per.get("allocations", 0)),
		int(dynamic.get("get", 0)), int(dynamic.get("set", 0)), int(dynamic.get("call", 0))])

func _refresh_state_tag() -> void:
	if _domain == null || _domain.document == null:
		return
	var manager: Variant = _domain.document.get("f__stateManager")
	if manager == null:
		return
	var stack: Variant = manager.get("f_stack")
	if !(stack is As3Data.As3Array) || stack.elements.is_empty():
		return
	var active: As3Object = stack.elements.back()
	_state = active._as3_class_name().split(".")[-1]
	_domain.set_profile_tag("state", _state)
