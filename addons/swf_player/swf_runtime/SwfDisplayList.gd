@tool
extends RefCounted;

const Timeline = preload("../swf_phaser/SwfTimeline.gd");

var placements : Dictionary = {};
var _command_index : int = 0;
var _frame : int = -1;
var _next_identity : int = 0;

func apply(commands : Array, through_frame : int, linkage : Dictionary) -> Dictionary :
	if (through_frame < _frame) :
		reset();
	_frame = through_frame;
	while _command_index < commands.size() :
		var command : Dictionary = commands[_command_index];
		if (command.frame > through_frame) :
			break;
		_command_index += 1;
		match int(command.tag) :
			4, 26, 70, 94 :
				_place(command, linkage);
			5, 28 :
				var previous : Dictionary = placements.get(command.depth, {});
				if (!previous.is_empty() && (command.character == 0 || previous.character == command.character)) :
					placements.erase(command.depth);
	return placements;

func reset() -> void :
	placements.clear();
	_command_index = 0;
	_frame = -1;

func _place(command : Dictionary, linkage : Dictionary) -> void :
	var previous : Dictionary = placements.get(command.depth, {});
	var data : Dictionary = (previous if command.move && !previous.is_empty() else Timeline.DEFAULT).duplicate();
	data.merge(command.properties, true);
	if (command.properties.has("linkage_class") && !command.properties.has("character")) :
		data.character = linkage.get(command.properties.linkage_class, data.character);
	if (data.character == 0) :
		return;
	if (!command.move || previous.is_empty() || previous.character != data.character) :
		_next_identity += 1;
		data.instance_id = _next_identity;
		data.birth_frame = command.frame;
	placements[command.depth] = data;
