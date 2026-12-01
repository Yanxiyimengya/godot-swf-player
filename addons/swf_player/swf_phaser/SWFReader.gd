@tool
extends RefCounted;

const TWIPS : float = 20.0;

var data : PackedByteArray;
var pos : int = 0;
var bit_offset : int = 0;
var failed : bool = false;

func _init(bytes : PackedByteArray) -> void :
	data = bytes;

func remaining() -> int :
	return data.size() - pos;

# 未读取的位数，含当前字节中尚未消费的位
func bits_remaining() -> int :
	return data.size() * 8 - (pos * 8 + bit_offset);

func align_byte() -> void :
	if (bit_offset != 0) :
		pos += 1;
		bit_offset = 0;

func require(count : int) -> bool :
	if (failed || count < 0 || count > remaining()) :
		failed = true;
		return false;
	return true;

func bytes(count : int) -> PackedByteArray :
	align_byte();
	if (! require(count)) :
		return PackedByteArray();
	var section : PackedByteArray = data.slice(pos, pos + count);
	pos += count;
	return section;

func u8() -> int :
	align_byte();
	if (! require(1)) :
		return 0;
	pos += 1;
	return data[pos - 1];

func u16() -> int :
	align_byte();
	if (! require(2)) :
		return 0;
	pos += 2;
	return data.decode_u16(pos - 2);

func i16() -> int :
	var value : int = u16();
	return value - 65536 if value >= 32768 else value;

func u32() -> int :
	align_byte();
	if (! require(4)) :
		return 0;
	pos += 4;
	return data.decode_u32(pos - 4);

func i32() -> int :
	var value : int = u32();
	return value - 0x100000000 if value >= 0x80000000 else value;

func f32() -> float :
	align_byte();
	if (! require(4)) :
		return 0.0;
	pos += 4;
	var value : float = data.decode_float(pos - 4);
	if (! is_finite(value)) :
		failed = true;
		return 0.0;
	return value;

func ub(count : int) -> int :
	if (count == 0) :
		return 0;
	@warning_ignore("integer_division")
	if (! require((bit_offset + count + 7) / 8)) :
		return 0;
	var value : int = 0;
	while (count > 0) :
		var take : int = mini(count, 8 - bit_offset);
		value = (value << take) | ((data[pos] >> (8 - bit_offset - take)) & ((1 << take) - 1));
		bit_offset += take;
		count -= take;
		if (bit_offset == 8) :
			bit_offset = 0;
			pos += 1;
	return value;

func sb(count : int) -> int :
	var value : int = ub(count);
	if (count > 0 && (value & (1 << (count - 1))) != 0) :
		value -= 1 << count;
	return value;

func vu32() -> int :
	var value : int = 0;
	for shift in range(0, 35, 7) :
		var byte : int = u8();
		value |= (byte & 127) << shift;
		if (byte < 128) :
			if (value > 0xffffffff) :
				failed = true;
			return value;
	failed = true;
	return 0;

func string() -> String :
	align_byte();
	if (! require(1)) :
		return "";
	var end : int = data.find(0, pos);
	if (end < 0) :
		failed = true;
		return "";
	var value : String = data.slice(pos, end).get_string_from_utf8();
	pos = end + 1;
	return value;

func color(alpha : bool = true) -> Color :
	var red : int = u8();
	var green : int = u8();
	var blue : int = u8();
	return Color8(red, green, blue, u8() if alpha else 255);

func rect() -> Rect2 :
	align_byte();
	var count : int = ub(5);
	var x_min : int = sb(count);
	var x_max : int = sb(count);
	var y_min : int = sb(count);
	var y_max : int = sb(count);
	align_byte();
	return Rect2(Vector2(x_min, y_min) / TWIPS, Vector2(x_max - x_min, y_max - y_min) / TWIPS);

# 仅转换平移单位
func matrix() -> Transform2D :
	align_byte();
	var x : Vector2 = Vector2.RIGHT;
	var y : Vector2 = Vector2.DOWN;
	if (ub(1)) :
		var count : int = ub(5);
		x.x = sb(count) / 65536.0;
		y.y = sb(count) / 65536.0;
	if (ub(1)) :
		var count : int = ub(5);
		x.y = sb(count) / 65536.0;
		y.x = sb(count) / 65536.0;
	var count : int = ub(5);
	var origin : Vector2 = Vector2(sb(count), sb(count)) / TWIPS;
	align_byte();
	return Transform2D(x, y, origin);

func color_transform(alpha : bool) -> Array[Color] :
	align_byte();
	var has_add : int = ub(1);
	var has_mult : int = ub(1);
	var count : int = ub(4);
	var mult : Color = Color.WHITE;
	var add : Color = Color(0, 0, 0, 0);
	if (has_mult) :
		mult = Color(sb(count) / 256.0, sb(count) / 256.0, sb(count) / 256.0,
			sb(count) / 256.0 if alpha else 1.0);
	if (has_add) :
		add = Color(sb(count) / 255.0, sb(count) / 255.0, sb(count) / 255.0,
			sb(count) / 255.0 if alpha else 0.0);
	align_byte();
	return [mult, add];
