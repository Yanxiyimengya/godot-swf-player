@tool
extends RefCounted;

const Bitmaps = preload("SwfBitmaps.gd");
const CONVERT_SHADER : Shader = preload("SwfBitmapConvert.gdshader");
const LIMIT : int = 2048;
const MIN_PIXELS : int = 4096;

var _images : Dictionary;
var _pending : Dictionary = {};
var _textures : Array[ImageTexture] = [];
var _cursor : Vector2i = Vector2i.ZERO;
var _row_height : int = 0;
var _width : int = 0;
var _available : bool = true;
var _viewport : RID;
var _canvas : RID;
var _item : RID;
var _material : RID;
var _lookup : ImageTexture;

func _init(images : Dictionary) -> void :
	_images = images;

func has_pending(character : int) -> bool :
	return _pending.has(character);

func enqueue(character : int, size : Vector2i, raw : PackedByteArray) -> bool :
	if (!_available || size.x > LIMIT || size.y > LIMIT || size.x * size.y < MIN_PIXELS) :
		return false;
	if (_cursor.x + size.x > LIMIT) :
		_cursor = Vector2i(0, _cursor.y + _row_height);
		_row_height = 0;
	if (_cursor.y + size.y > LIMIT) :
		flush();
		if (!_available) :
			return false;
	var rect : Rect2i = Rect2i(_cursor, size);
	_pending[character] = [rect, raw];
	_cursor.x += size.x;
	_width = maxi(_width, _cursor.x);
	_row_height = maxi(_row_height, size.y);
	return true;

func flush() -> void :
	if (_pending.is_empty()) :
		return;
	var atlas : Image = _render();
	RenderingServer.canvas_item_clear(_item);
	_textures.clear();
	for character : int in _pending :
		var entry : Array = _pending[character];
		var rect : Rect2i = entry[0];
		var image : Image = atlas.get_region(rect) if atlas != null else Bitmaps.argb_to_image(rect.size, entry[1]);
		_images[character] = ImageTexture.create_from_image(image);
	_pending.clear();
	_cursor = Vector2i.ZERO;
	_row_height = 0;
	_width = 0;
	_available = atlas != null;

func _render() -> Image :
	if (!_viewport.is_valid()) :
		_create_target();
	for entry : Array in _pending.values() :
		var rect : Rect2i = entry[0];
		var image : Image = Image.create_from_data(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8, entry[1]);
		var texture : ImageTexture = ImageTexture.create_from_image(image);
		_textures.append(texture);
		RenderingServer.canvas_item_add_texture_rect(_item, Rect2(rect), texture.get_rid());
	var size : Vector2i = Vector2i(_width, _cursor.y + _row_height);
	RenderingServer.viewport_set_size(_viewport, size.x, size.y);
	RenderingServer.viewport_set_update_mode(_viewport, RenderingServer.VIEWPORT_UPDATE_ONCE);
	RenderingServer.force_draw(false);
	var image : Image = RenderingServer.texture_2d_get(RenderingServer.viewport_get_texture(_viewport));
	if (image == null || image.is_empty() || image.get_size() != size || image.get_format() != Image.FORMAT_RGBA8) :
		return null;
	return image;

func _create_target() -> void :
	_viewport = RenderingServer.viewport_create();
	_canvas = RenderingServer.canvas_create();
	_item = RenderingServer.canvas_item_create();
	_material = RenderingServer.material_create();
	var table : Image = Image.create_from_data(256, 256, false, Image.FORMAT_R8, Bitmaps.argb_table());
	_lookup = ImageTexture.create_from_image(table);
	RenderingServer.material_set_shader(_material, CONVERT_SHADER.get_rid());
	RenderingServer.material_set_param(_material, &"lookup", _lookup.get_rid());
	RenderingServer.canvas_item_set_material(_item, _material);
	RenderingServer.canvas_item_set_parent(_item, _canvas);
	RenderingServer.canvas_item_set_default_texture_filter(_item, RenderingServer.CANVAS_ITEM_TEXTURE_FILTER_NEAREST);
	RenderingServer.viewport_attach_canvas(_viewport, _canvas);
	RenderingServer.viewport_set_disable_3d(_viewport, true);
	RenderingServer.viewport_set_transparent_background(_viewport, true);
	RenderingServer.viewport_set_active(_viewport, true);

func release() -> void :
	if (_viewport.is_valid()) :
		RenderingServer.free_rid(_item);
		RenderingServer.free_rid(_viewport);
		RenderingServer.free_rid(_canvas);
		RenderingServer.free_rid(_material);
		_viewport = RID();
	_lookup = null;
	_pending.clear();
