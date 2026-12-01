@tool
extends RefCounted;

const Reader = SwfParser.Reader;
const INSTRUCTION_LIMIT : int = 10000;

var variables : Dictionary = {};

func execute(blocks : Array, command : Callable, trace_output : Callable) -> Error :
	var stack : Array = [];
	var constants : PackedStringArray = [];
	var budget : int = INSTRUCTION_LIMIT;
	for bytes : PackedByteArray in blocks :
		var reader = Reader.new(bytes);
		while (reader.remaining() > 0 && ! reader.failed) :
			budget -= 1;
			if (budget < 0) :
				return ERR_TIMEOUT;
			var opcode : int = reader.u8();
			if (opcode == 0) :
				break;
			var size : int = reader.u16() if opcode >= 0x80 else 0;
			var payload = Reader.new(reader.bytes(size));
			if (reader.failed) :
				return ERR_FILE_CORRUPT;
			match opcode :
				0x04, 0x05, 0x06, 0x07 :
					command.call(opcode, null);
				0x17 :
					if (! stack.is_empty()) :
						stack.pop_back();
				0x1c :
					var key : String = str(stack.pop_back());
					stack.push_back(variables.get(key));
				0x1d :
					var value : Variant = stack.pop_back();
					var key : String = str(stack.pop_back());
					variables[key] = value;
				0x26 :
					trace_output.call(str(stack.pop_back()));
				0x81 :
					command.call(opcode, payload.u16());
				0x88 :
					constants.clear();
					var count : int = payload.u16();
					for index : int in range(count) :
						constants.append(payload.string());
						if (payload.failed) :
							break;
				0x8c :
					command.call(opcode, payload.string());
				0x96 :
					while (payload.remaining() > 0 && ! payload.failed) :
						match payload.u8() :
							0: stack.append(payload.string());
							2, 3: stack.append(null);
							5: stack.append(payload.u8() != 0);
							7: stack.append(payload.i32());
							8, 9:
								var kind : int = payload.data[payload.pos - 1];
								var index : int = payload.u8() if kind == 8 else payload.u16();
								if (index >= constants.size()) :
									return ERR_FILE_CORRUPT;
								stack.append(constants[index]);
							_: return ERR_UNAVAILABLE;
				0x99, 0x9d :
					var offset : int = payload.i16();
					if (opcode == 0x99 || bool(stack.pop_back())) :
						var target : int = reader.pos + offset;
						if (target < 0 || target > bytes.size()) :
							return ERR_FILE_CORRUPT;
						reader.pos = target;
				_ :
					return ERR_UNAVAILABLE;
			if (payload.failed) :
				return ERR_FILE_CORRUPT;
	return OK;
