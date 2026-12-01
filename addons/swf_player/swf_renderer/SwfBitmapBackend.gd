@tool
class_name SwfBitmapBackend extends RefCounted;

## Abstract bitmap rendering backend interface.
## Allows swapping the underlying driver (e.g. RenderingServer vs RenderingDevice)
## without changing AVM2/AOT runtime or Flash BitmapData API code.

enum DirtyState {
	CLEAN = 0,
	CPU_DIRTY = 1,
	GPU_DIRTY = 2,
}

class Surface extends RefCounted:
	var width : int = 0;
	var height : int = 0;
	var transparent : bool = true;
	var disposed : bool = false;
	var locked : bool = false;
	var dirty_state : int = DirtyState.CLEAN;
	var cpu_image : Image;
	var cpu_texture : ImageTexture;
	var solid_region : Rect2i;
	var solid_color : Color;
	var gpu_viewport : SubViewport;
	var gpu_canvas : RID;
	var gpu_items : Array[RID] = [];
	var gpu_materials : Array[ShaderMaterial] = [];
	var gpu_sources : Array[Texture2D] = [];
	var gpu_item_cursor : int = 0;
	var gpu_batch_item : RID;
	var gpu_batch_smooth : bool = false;
	var gpu_batch_xform : bool = false;
	var gpu_batch_mat_key : int = -2;
	var has_pending_ct : bool = false;
	var pending_ct_rect : Rect2i;
	var pending_ct_mult : Color = Color.WHITE;
	var pending_ct_offset : Color = Color(0.0, 0.0, 0.0, 0.0);

	func release_gpu() -> void :
		for item : RID in gpu_items :
			RenderingServer.free_rid(item);
		gpu_items.clear();
		gpu_materials.clear();
		gpu_sources.clear();
		if (is_instance_valid(gpu_viewport)) :
			gpu_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED;
			gpu_viewport.queue_free();
		gpu_viewport = null;

	func _notification(what : int) -> void :
		if (what == NOTIFICATION_PREDELETE) :
			for item : RID in gpu_items :
				RenderingServer.free_rid(item);
			if (is_instance_valid(gpu_viewport)) :
				gpu_viewport.queue_free();

func set_profiling(_enabled : bool) -> void :
	pass;

func get_profile_snapshot() -> Dictionary :
	return {};

func attach_host(_host : Node) -> void :
	pass;

func set_render_parent(_viewport : RID) -> void :
	pass;

func create_surface(_width : int, _height : int, _transparent : bool, _fill_argb : int) -> Surface :
	return null;

func create_from_image(_image : Image, _transparent : bool = true) -> Surface :
	return null;

func release_surface(_surface : Surface) -> void :
	pass;

func release_all() -> void :
	pass;

func fill_rect(_surface : Surface, _rect : Rect2i, _argb : int) -> void :
	pass;

func copy_pixels(_dst : Surface, _src : Surface, _src_rect : Rect2i, _dst_pos : Vector2i,
		_alpha_src : Surface = null, _alpha_pos : Vector2i = Vector2i.ZERO, _merge_alpha : bool = false) -> void :
	pass;

func copy_channel(_dst : Surface, _src : Surface, _src_rect : Rect2i, _dst_pos : Vector2i,
		_src_channel : int, _dst_channel : int) -> void :
	pass;

func color_transform(_surface : Surface, _rect : Rect2i, _mult : Color, _offset : Color) -> void :
	pass;

func draw_bitmap(_dst : Surface, _src : Surface, _matrix : Transform2D, _mult : Color, _offset : Color,
		_blend : String, _clip_rect : Variant, _smooth : bool) -> Error :
	return ERR_UNAVAILABLE;

func get_pixel(_surface : Surface, _x : int, _y : int, _include_alpha : bool) -> int :
	return 0;

func set_pixel(_surface : Surface, _x : int, _y : int, _argb : int, _include_alpha : bool) -> void :
	pass;

func get_texture(_surface : Surface) -> Texture2D :
	return null;

func sync_cpu(_surface : Surface) -> Image :
	return _surface.cpu_image if _surface != null else null;

func unlock(_surface : Surface) -> bool :
	if (_surface == null) :
		return false;
	_surface.locked = false;
	return _surface.dirty_state != DirtyState.CLEAN;
