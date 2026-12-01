@tool
class_name SwfAotCompiler extends RefCounted;

## Top-level AOT compiler entry point.
## Used both at import time (embedding GDScript sub-resources into SwfFilm)
## and at runtime as a Mini-JIT for dynamically loaded SWF bytes.

const Abc = preload("../swf_runtime/avm2/SwfAbc.gd");
const Linker = preload("SwfAotLinker.gd");
const Codegen = preload("SwfAotCodegen.gd");

const AOT_FORMAT_VERSION : int = 15;

static func compile_film(film : SwfFilm, validate_shards : bool = true) -> Dictionary :
	if (film == null || film.abc_blocks.is_empty()) :
		return {"status": OK, "shards": [] as Array[GDScript], "shard_sources": PackedStringArray(),
			"class_to_shard": {}, "asset_stubs": {}, "diagnostic": ""};

	var decoded : Array = [];
	for i : int in range(film.abc_blocks.size()) :
		var tag : int = film.abc_tag_codes[i] if i < film.abc_tag_codes.size() else 82;
		var abc : Variant = Abc.from_swf_tag(tag, film.abc_blocks[i]);
		if (abc is int) :
			return {"status": abc, "shards": [] as Array[GDScript], "shard_sources": PackedStringArray(),
				"class_to_shard": {}, "asset_stubs": {},
				"diagnostic": "ABC %d decode error: %s" % [i, error_string(abc)]};
		decoded.append(abc);

	var link_info : Dictionary = Linker.link_film(film, decoded);
	var doc_qname : String = "";
	for sym_name : String in film.symbol_classes :
		if (film.symbol_classes[sym_name] == 0) :
			doc_qname = sym_name;
			break;
	link_info["doc_qname"] = doc_qname;

	var shard_sources := PackedStringArray();
	var class_to_shard : Dictionary = {};
	if (!link_info.classes.is_empty() || !link_info.get("scripts", []).is_empty()) :
		var gen := Codegen.new();
		var out : Dictionary = gen.generate_sharded_sources(link_info);
		if (out.status != OK) :
			return {"status": out.status, "shards": [] as Array[GDScript], "shard_sources": PackedStringArray(),
				"class_to_shard": {}, "asset_stubs": link_info.asset_stubs,
				"diagnostic": out.get("diagnostic", "AOT codegen failed")};
		shard_sources = out.shard_sources;
		class_to_shard = out.class_to_shard;
		if (validate_shards && !shard_sources.is_empty()) :
			for si : int in range(shard_sources.size()) :
				var script := GDScript.new();
				script.source_code = shard_sources[si];
				var reload_err : Error = script.reload();
				if (reload_err != OK) :
					return {"status": reload_err, "shards": [] as Array[GDScript], "shard_sources": PackedStringArray(),
						"class_to_shard": {}, "asset_stubs": link_info.asset_stubs,
						"diagnostic": "AOT GDScript shard %d compile failed (%s)" % [si, error_string(reload_err)]};

	return {
		"status": OK,
		"shards": [] as Array[GDScript],
		"shard_sources": shard_sources,
		"class_to_shard": class_to_shard,
		"asset_stubs": link_info.asset_stubs,
		"diagnostic": "",
	};
