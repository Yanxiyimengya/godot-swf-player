class_name SwfParserStateMachine extends RefCounted;
## 用于构建时间轴序列合集的状态机
## 它主要维护一个以深度区分的时间轴的关键帧状态机,并提供方法将当前帧的处理推送至时间轴

var current_frame : int = 1;
var timelines : Dictionary[int, SwfAnimationTimeline] = {}; # 时间轴集合
var timeline_states : Dictionary[int, SwfAnimationKeyFrame] = {}; # 时间轴上的帧
var states_changed_in_current_frame : Dictionary[int, bool] = {}; # 所有时间轴上的帧是否在这一帧发生改变?
var timeline_pervious : Dictionary[int, int] = {}; # 记录时间轴上的上一个有效帧

func get_frame_attribute(layer : int, property : String) -> Variant : 
	if (timeline_states.has(layer)) : 
		return timeline_states[layer].get(property);
	return null;

func set_frame_attribute(layer : int, property : String, value : Variant) : 
	if (!timeline_states.has(layer)) : 
		timeline_states[layer] = SwfAnimationKeyFrame.new();
		states_changed_in_current_frame[layer] = true;
	var property_value : Variant = timeline_states[layer].get(property);
	if (property_value == null || property_value == value) : 
		return;
	timeline_states[layer].set(property, value);
	states_changed_in_current_frame[layer] = true;

func set_frmae(layer : int, new_frame : SwfAnimationKeyFrame) : 
	if (new_frame == null) : 
		return clear_frame(layer);
	timeline_states[layer] = new_frame.duplicate(true);
	states_changed_in_current_frame[layer] = true;

func clear_frame(layer : int) : 
	if (timeline_states.has(layer)) :
		timeline_states.erase(layer);

func update_layer(layer : int) : 
	if (!timelines.has(layer)) : 
		timelines[layer] = SwfAnimationTimeline.new();
		timelines[layer].depth = layer;
	if (!timeline_states.has(layer)) : 
		return;
	if (true || states_changed_in_current_frame.has(layer)) : 
		timeline_states[layer].frame_index = current_frame;
		if (timeline_pervious.has(layer)) : 
			timeline_states[layer].adjacent_frame.x = timeline_pervious[layer];
			timelines[layer].keyframes[timeline_pervious[layer]].adjacent_frame.y = current_frame;
			# 计算前后帧的相邻关系
		timelines[layer].length = current_frame;
		timelines[layer].keyframes[current_frame] = timeline_states[layer].duplicate(true); # 推送一帧
		timeline_pervious[layer] = current_frame;
		states_changed_in_current_frame.erase(layer);
	# 更新一个图层的状态,不增加帧

func update_frame(layer : int) : 
	states_changed_in_current_frame[layer] = true;

func submit_frames() : 
	for i : int in timeline_states : 
		update_layer(i);
	states_changed_in_current_frame.clear();
	current_frame += 1;
	# 更新全部图层,并累加帧

func get_result() -> Dictionary[int, SwfAnimationTimeline] : 
	return timelines;
	# 返回时间轴结果
