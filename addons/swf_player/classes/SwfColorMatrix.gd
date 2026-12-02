class_name SwfColorMatrix extends Resource;

@export var has_alpha : bool = false;
@export var add : Color = Color(0,0,0,0);
@export var mult : Color = Color(0,0,0,0);

func _init(add : Color = Color(0,0,0,0), mult : Color = Color(0,0,0,0)) -> void:
	self.add = add;
	self.mult = mult;
