@tool
extends RefCounted;

const STATE_COUNT : int = 12;
const POSITION_STATES : int = 16;
const TOP : int = 1 << 24;

class LengthModel :
	var choice : PackedInt32Array = SwfLZMAReader.probabilities(2);
	var low : PackedInt32Array = SwfLZMAReader.probabilities(POSITION_STATES * 8);
	var middle : PackedInt32Array = SwfLZMAReader.probabilities(POSITION_STATES * 8);
	var high : PackedInt32Array = SwfLZMAReader.probabilities(256);

	func read(decoder : SwfLZMAReader, position : int) -> int :
		if (decoder.bit(choice, 0) == 0) :
			return decoder.tree(low, position * 8, 3) + 2;
		if (decoder.bit(choice, 1) == 0) :
			return decoder.tree(middle, position * 8, 3) + 10;
		return decoder.tree(high, 0, 8) + 18;

class SwfLZMAReader :
	var input : PackedByteArray;
	var cursor : int = 17;
	var range_value : int = 0xffffffff;
	var code : int = 0;
	var failed : bool = false;

	static func probabilities(count : int) -> PackedInt32Array :
		var result : PackedInt32Array = PackedInt32Array();
		result.resize(count);
		result.fill(1024);
		return result;

	func byte() -> int :
		if (cursor >= input.size()) :
			failed = true;
			return 0;
		cursor += 1;
		return input[cursor - 1];

	func normalize() -> void :
		range_value <<= 8;
		code = ((code << 8) | byte()) & 0xffffffff;

	func bit(model : PackedInt32Array, index : int) -> int :
		if (range_value < TOP) :
			normalize();
		var chance : int = model[index];
		var boundary : int = (range_value >> 11) * chance;
		if (code < boundary) :
			range_value = boundary;
			model[index] = chance + ((2048 - chance) >> 5);
			return 0;
		range_value -= boundary;
		code -= boundary;
		model[index] = chance - (chance >> 5);
		return 1;

	func tree(model : PackedInt32Array, base : int, count : int) -> int :
		var node : int = 1;
		for i in count :
			node = (node << 1) | bit(model, base + node);
		return node - (1 << count);

	func reverse_tree(model : PackedInt32Array, base : int, count : int) -> int :
		var node : int = 1;
		var result : int = 0;
		for i in count :
			var digit : int = bit(model, base + node);
			node = (node << 1) | digit;
			result |= digit << i;
		return result;

	func direct(count : int) -> int :
		var result : int = 0;
		for i in count :
			if (range_value < TOP) :
				normalize();
			range_value >>= 1;
			result <<= 1;
			if (code >= range_value) :
				code -= range_value;
				result |= 1;
		return result;

static func decompress(input : PackedByteArray, expected : int) -> PackedByteArray :
	if (input.size() < 22 || input[12] >= 225) :
		return PackedByteArray();
	var packed_length : int = input.decode_u32(8);
	if (packed_length != input.size() - 17 && packed_length != input.size() - 12) :
		return PackedByteArray();
	var properties : int = input[12];
	var lc : int = properties % 9;
	@warning_ignore("integer_division")
	var lp : int = (properties / 9) % 5;
	@warning_ignore("integer_division")
	var pb : int = (properties / 9) / 5;
	var dict_size : int = maxi(4096, input.decode_u32(13));
	var pos_mask : int = (1 << pb) - 1;
	var literal_mask : int = (1 << lp) - 1;
	var decoder : SwfLZMAReader = SwfLZMAReader.new();
	decoder.input = input;
	if (decoder.byte() != 0) :
		return PackedByteArray();
	for i in 4 :
		decoder.code = (decoder.code << 8) | decoder.byte();
	var matches : PackedInt32Array = SwfLZMAReader.probabilities(STATE_COUNT * POSITION_STATES);
	var repetitions : PackedInt32Array = SwfLZMAReader.probabilities(STATE_COUNT);
	var rep0_matches : PackedInt32Array = SwfLZMAReader.probabilities(STATE_COUNT * POSITION_STATES);
	var rep0_select : PackedInt32Array = SwfLZMAReader.probabilities(STATE_COUNT);
	var rep1_select : PackedInt32Array = SwfLZMAReader.probabilities(STATE_COUNT);
	var rep2_select : PackedInt32Array = SwfLZMAReader.probabilities(STATE_COUNT);
	var slots : PackedInt32Array = SwfLZMAReader.probabilities(4 * 64);
	var distances : PackedInt32Array = SwfLZMAReader.probabilities(114);
	var alignment : PackedInt32Array = SwfLZMAReader.probabilities(16);
	var literals : PackedInt32Array = SwfLZMAReader.probabilities(768 << (lc + lp));
	var new_length : LengthModel = LengthModel.new();
	var repeated_length : LengthModel = LengthModel.new();
	var repeats : PackedInt64Array = PackedInt64Array([0, 0, 0, 0]);
	var state : int = 0;
	var position : int = 0;
	var last : int = 0;
	var output : PackedByteArray = PackedByteArray();
	output.resize(expected);
	while (position < expected && ! decoder.failed) :
		var pos_state : int = position & pos_mask;
		var match_index : int = state * POSITION_STATES + pos_state;
		if (decoder.bit(matches, match_index) == 0) :
			var literal_base : int = (((position & literal_mask) << lc) + (last >> (8 - lc))) * 768;
			var match_byte : int = -1;
			if (state >= 7) :
				if (repeats[0] >= position) :
					return PackedByteArray();
				match_byte = output[position - repeats[0] - 1];
			last = decoder.tree(literals, literal_base, 8) if match_byte < 0 else read_literal(decoder, literals, literal_base, match_byte);
			output[position] = last;
			position += 1;
			if (state < 4) :
				state = 0;
			else :
				state -= 3 if state < 10 else 6;
			continue;
		var length : int = 1;
		if (decoder.bit(repetitions, state) == 1) :
			if (decoder.bit(rep0_select, state) == 0) :
				if (decoder.bit(rep0_matches, match_index) != 0) :
					length = repeated_length.read(decoder, pos_state);
			else :
				var index : int = 1;
				if (decoder.bit(rep1_select, state) != 0) :
					index = 2 + decoder.bit(rep2_select, state);
				var selected : int = repeats[index];
				for i in range(index, 0, -1) :
					repeats[i] = repeats[i - 1];
				repeats[0] = selected;
				length = repeated_length.read(decoder, pos_state);
			state = (9 if state < 7 else 11) if length == 1 else (8 if state < 7 else 11);
		else :
			length = new_length.read(decoder, pos_state);
			state = 7 if state < 7 else 10;
			for i in range(3, 0, -1) :
				repeats[i] = repeats[i - 1];
			var slot : int = decoder.tree(slots, mini(length - 2, 3) * 64, 6);
			var distance : int = slot;
			if (slot >= 4) :
				var bits : int = (slot >> 1) - 1;
				distance = (2 | (slot & 1)) << bits;
				if (slot < 14) :
					distance += decoder.reverse_tree(distances, distance - slot - 1, bits);
				else :
					distance += (decoder.direct(bits - 4) << 4) | decoder.reverse_tree(alignment, 0, 4);
			repeats[0] = distance;
		var back : int = repeats[0] + 1;
		if (back > position || back > dict_size || length > expected - position) :
			return PackedByteArray();
		var source : int = position - back;
		for i in length :
			output[position + i] = output[source + i];
		position += length;
		last = output[position - 1];
	return output if position == expected && ! decoder.failed else PackedByteArray();

static func read_literal(decoder : SwfLZMAReader, literals : PackedInt32Array, base : int, match_byte : int) -> int :
	var node : int = 1;
	while (node < 256) :
		var context : int = node;
		var expected_bit : int = 0;
		if (match_byte >= 0) :
			expected_bit = (match_byte >> 7) & 1;
			context += (1 + expected_bit) << 8;
			match_byte <<= 1;
		var digit : int = decoder.bit(literals, base + context);
		if (digit != expected_bit) :
			match_byte = -1;
		node = (node << 1) | digit;
	return node - 256;

