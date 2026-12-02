class_name SwfAnimationKeyFrame extends Resource;
## 时间轴关键帧对象

@export var frame_index : int = -1; ## 当前帧索引
@export var character_id : int = -1; ## 当前关键帧定义的对象资源
@export var transform : Transform2D = Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO); ## 表示关键帧的2D变换矩阵
@export var color_transform : SwfColorMatrix; ## 关键帧的颜色矩阵
@export var adjacent_frame : Vector2i = Vector2i(-1, -1); ## 与这个关键帧相邻的帧号
