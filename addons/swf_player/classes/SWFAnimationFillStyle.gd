class_name SWFAnimationFillStyle extends Resource;
## SWF形状的填充样式

enum FillType {
	SOLID_COLOR = 0x0, 
	LINEAR_GRADIENT = 0x10, 
	RADIAL_GRADIENT = 0x12, 
	FOCAL_RADIAL_GRADIENT = 0x13,
	REPEATING_BITMAP = 0x40,
	CLIPPED_BITMAP = 0x41,
	NONSMOOTHED_REPEATING_BITMAP = 0x42,
	NONSMOOTHED_CLIPPED_BITMAP = 0x43,
}; # 填充样式枚举

@export var type : FillType = FillType.SOLID_COLOR;
@export var color : Color;
@export var matrix : Transform2D; # 填充矩阵
@export var gradient : SWFAnimationGradient; # 填充渐变
@export var bitmap_id : int = -1; # 表示SWF影片中引用填充的位图资源ID
