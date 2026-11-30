class_name SWFAnimationSprite extends Resource
## 表示一个SWF可复用精灵

@export var name : String = "";
@export var frame_count : int = -1;
@export var timeline : Dictionary[int, SWFAnimationTimeline] = {}; ## 关键帧序列 Depth:Timeline
