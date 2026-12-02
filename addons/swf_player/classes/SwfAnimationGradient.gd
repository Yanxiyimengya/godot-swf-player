class_name SwfAnimationGradient extends Resource;
## SWF渐变信息
## 渐变使用 Godot 资源表示

@export var colors : Array[Color] = [];
@export var offsets : Array[int] = [];
@export var morph_colors : Array[Color] = [];
@export var morph_offsets : Array[int] = [];
@export var spread_mode : SpreadMode; 
@export var interpolation_mode : InterpolationMode;
# 从渐变正方形的左边缘到中心再到右边缘的位置
# 左边缘位于 -1.0，中心位于 0.0，右边缘位于 +1.0。这对于径向渐变特别有用

enum SpreadMode {
	Pad = 0, 			# 填充
	Reflect = 1,		# 反射
	Repeat = 2,			# 重复
}; # 环绕模式

enum InterpolationMode {
	Normal = 0, 		# 正常
	Liner = 1,			# 线性
}; # 插值模式
