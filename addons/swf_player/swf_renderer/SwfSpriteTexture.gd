@tool
extends PlaceholderTexture2D;

signal layout_changed(destination : Rect2, source : Rect2, clip_uv : bool);

# 由精灵提供矩形和像素对齐
# 合成器按这些矩形绘制
func _draw_rect_region(_canvas_item : RID, rect : Rect2, src_rect : Rect2,
		_modulate : Color, _transpose : bool, clip_uv : bool) -> void :
	layout_changed.emit(rect, src_rect, clip_uv);

