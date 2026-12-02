class_name SwfAnimationShape extends Resource;
## 表示一个SWF矢量形状

@export var bounds : Rect2; ## 形状可见边界
@export var is_morph : bool = false; ##  是否为可变形状
@export var rect_morph : Rect2i; ##  是否为可变形状目标边界
@export var has_strokes : bool = false; ## 是否包含描边
@export var rect_strokes : Rect2i; ## 描边边界
@export var stroke_rect_morph : Rect2i; ## 变形后的描边边界
@export var fill_styles : Array[SwfAnimationFillStyle];
@export var line_styles : Array[SwfAnimationLineStyle];
@export var points : Array[Vector2] = []; ## 形状路径信息
