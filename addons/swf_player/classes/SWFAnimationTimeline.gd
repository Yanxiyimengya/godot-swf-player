class_name SWFAnimationTimeline extends Resource;
## 时间轴对象

@export var depth : int = 0; ## 当前时间轴的深度层级
# 这个深度也就是时间轴的唯一标识符
var parent_depth : int = -1; ## 父时间轴的深度
@export var keyframes : Dictionary[int , SWFAnimationKeyFrame] = {}; ## 时间轴的关键帧列表
@export var length : int = -1; ## 时间轴的长度
