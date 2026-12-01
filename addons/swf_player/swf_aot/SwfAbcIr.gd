@tool
class_name SwfAbcIr extends RefCounted;

## Decodes AVM2 ABC method bodies into a flat IR instruction stream,
## strips debug opcodes (0xef/0xf0/0xf1), normalizes branch targets to instruction indices,
## and splits into CFG basic blocks (inspired by Ruffle's verify.rs & blocks.rs).

const Reader = SwfParser.Reader;

const BRANCH_OPS : Array[int] = [
	0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12,
	0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a
];

static func decode_body(body : Dictionary) -> Dictionary :
	var bytes : PackedByteArray = body.code;
	var code_size : int = bytes.size();
	var r := Reader.new(bytes);
	var raw_ops : Array[Dictionary] = [];
	var byte_to_ir : Dictionary = {}; # byte_offset -> ir_index

	while r.pos < code_size && !r.failed :
		var start_pos : int = r.pos;
		var op : int = r.u8();
		# Strip debug opcodes (0xef debug, 0xf0 debugline, 0xf1 debugfile)
		# Map their byte offsets to the NEXT real instruction so jumps targeting debug ops stay valid.
		if (op == 0xef) :
			byte_to_ir[start_pos] = raw_ops.size();
			r.u8(); r.vu32(); r.u8(); r.vu32();
			continue;
		if (op == 0xf0 || op == 0xf1) :
			byte_to_ir[start_pos] = raw_ops.size();
			r.vu32();
			continue;
		if (op == 0x02 || op == 0x09) : # nop / label
			byte_to_ir[start_pos] = raw_ops.size();
			continue;

		byte_to_ir[start_pos] = raw_ops.size();
		var inst : Dictionary = {"op": op, "pos": start_pos};
		if (op in BRANCH_OPS) :
			var off : int = r.u8() | (r.u8() << 8) | (r.u8() << 16);
			if (off & 0x800000) :
				off -= 0x1000000;
			inst.target_byte = r.pos + off;
		elif (op == 0x1b) : # lookupswitch
			var def_off : int = r.u8() | (r.u8() << 8) | (r.u8() << 16);
			if (def_off & 0x800000) : def_off -= 0x1000000;
			var case_cnt : int = r.vu32();
			var case_bytes : PackedInt32Array = PackedInt32Array();
			for _c : int in range(case_cnt + 1) :
				var co : int = r.u8() | (r.u8() << 8) | (r.u8() << 16);
				if (co & 0x800000) : co -= 0x1000000;
				case_bytes.append(start_pos + co);
			inst.default_byte = start_pos + def_off;
			inst.case_bytes = case_bytes;
		elif (op == 0x24 || op == 0x65) : # pushbyte / getscopeobject
			inst.a = r.u8();
		elif (op == 0x25) : # pushshort
			var v : int = r.vu32() & 0xffff;
			inst.a = v - 65536 if v >= 32768 else v;
		elif (op in [0x04, 0x05, 0x06, 0x08, 0x2c, 0x2d, 0x2e, 0x2f, 0x40, 0x41, 0x42, 0x49, 0x53, 0x55, 0x56,
				0x58, 0x59, 0x5a, 0x5b, 0x5d, 0x5e, 0x5f, 0x60, 0x61, 0x62, 0x63, 0x66, 0x68, 0x6a, 0x6c, 0x6d, 0x6e, 0x6f,
				0x80, 0x86, 0x92, 0x94, 0xb2, 0xc2, 0xc3]) :
			inst.a = r.vu32();
		elif (op in [0x32, 0x43, 0x44, 0x45, 0x46, 0x4a, 0x4c, 0x4e, 0x4f]) :
			inst.a = r.vu32();
			inst.b = r.vu32();
		raw_ops.append(inst);

	if (r.failed) :
		return {"error": ERR_FILE_CORRUPT, "detail": "reader failed at pos %d/%d" % [r.pos, code_size]};

	byte_to_ir[code_size] = raw_ops.size();
	var jump_targets : Dictionary = {0: true};

	# Resolve byte offsets -> IR instruction indices
	# Note: Flash compilers (mxmlc) occasionally emit unreachable dead jump bytes right after return/jump;
	# tolerate unresolved targets on dead instructions (matching Ruffle's reachability-based verifier).
	for inst : Dictionary in raw_ops :
		if (inst.has("target_byte")) :
			var tgt : int = byte_to_ir.get(inst.target_byte, -1);
			if (tgt < 0 || tgt > raw_ops.size()) :
				inst.op = 0x02; # Neutralize dead/unreachable branch
				inst.erase("target_byte");
				continue;
			inst.target = tgt;
			jump_targets[tgt] = true;
		elif (inst.op == 0x1b) :
			var dtgt : int = byte_to_ir.get(inst.default_byte, -1);
			if (dtgt < 0) :
				inst.op = 0x02;
				continue;
			inst.default_target = dtgt;
			jump_targets[dtgt] = true;
			var ctgts := PackedInt32Array();
			for cb : int in inst.case_bytes :
				var ct : int = byte_to_ir.get(cb, dtgt);
				ctgts.append(ct);
				jump_targets[ct] = true;
			inst.case_targets = ctgts;

	# Resolve exception handler ranges
	var exceptions : Array[Dictionary] = [];
	for ex : PackedInt32Array in body.get("exceptions", []) :
		if (ex.size() >= 5) :
			var f_ir : int = byte_to_ir.get(ex[0], 0);
			var t_ir : int = byte_to_ir.get(ex[1], raw_ops.size());
			var tgt_ir : int = byte_to_ir.get(ex[2], -1);
			if (tgt_ir >= 0) :
				jump_targets[tgt_ir] = true;
				exceptions.append({"from": f_ir, "to": t_ir, "target": tgt_ir, "exc_type": ex[3], "var_name": ex[4]});

	# Split into basic blocks (Ruffle blocks.rs style)
	var blocks : Array[Dictionary] = [];
	var ir_to_block : Dictionary = {};
	var cur_start : int = 0;
	var n : int = raw_ops.size();
	for i : int in range(n) :
		var op : int = raw_ops[i].op;
		var is_term : bool = op == 0x10 || op == 0x47 || op == 0x48 || op == 0x03 || op == 0x1b;
		var next_is_target : bool = (i + 1 < n) && jump_targets.has(i + 1);
		if (is_term || next_is_target || i == n - 1) :
			var bid : int = blocks.size();
			ir_to_block[cur_start] = bid;
			blocks.append({"id": bid, "start": cur_start, "end": i + 1, "entry_sp": -1, "entry_sc": -1});
			cur_start = i + 1;

	# Map jump targets to block IDs
	for inst : Dictionary in raw_ops :
		if (inst.has("target")) :
			inst.target_block = ir_to_block.get(inst.target, -1);
		elif (inst.op == 0x1b) :
			inst.default_block = ir_to_block.get(inst.default_target, -1);
			var cbs := PackedInt32Array();
			for ct : int in inst.case_targets :
				cbs.append(ir_to_block.get(ct, -1));
			inst.case_blocks = cbs;
	for ex : Dictionary in exceptions :
		ex.target_block = ir_to_block.get(ex.target, -1);

	# Obfuscated movies interleave dead padding blocks full of junk instructions
	# after unconditional jumps. Mark which blocks real control flow can enter so
	# codegen never has to translate (or reject) unreachable garbage.
	var reachable : Dictionary = {};
	var pending : Array[int] = [0];
	for ex : Dictionary in exceptions :
		if (int(ex.get("target_block", -1)) >= 0) :
			pending.append(int(ex.target_block));
	while (!pending.is_empty()) :
		var bid : int = pending.pop_back();
		if (bid < 0 || bid >= blocks.size() || reachable.has(bid)) :
			continue;
		reachable[bid] = true;
		for idx : int in range(int(blocks[bid].start), int(blocks[bid].end)) :
			var inst : Dictionary = raw_ops[idx];
			var iop : int = int(inst.op);
			if (iop >= 0x0c && iop <= 0x1a) :
				pending.append(int(inst.target_block));
			elif (iop == 0x1b) :
				pending.append(int(inst.default_block));
				for cb : int in inst.case_blocks :
					pending.append(int(cb));
		var last : Dictionary = raw_ops[int(blocks[bid].end) - 1];
		var last_op : int = int(last.op);
		if (last_op != 0x10 && last_op != 0x1b && last_op != 0x47 && last_op != 0x48 && last_op != 0x03) :
			pending.append(bid + 1);
	for bid : int in range(blocks.size()) :
		blocks[bid]["reachable"] = reachable.has(bid);

	return {
		"error": OK,
		"ops": raw_ops,
		"blocks": blocks,
		"ir_to_block": ir_to_block,
		"exceptions": exceptions,
	};
