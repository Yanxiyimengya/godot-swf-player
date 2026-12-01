@tool
extends RefCounted;

const Reader = preload("SwfReader.gd");
const RATES : Array = [5512, 11025, 22050, 44100];
const INDEX_DELTA : Array = [
	[-1, 2], [-1, -1, 2, 4], [-1, -1, -1, -1, 2, 4, 6, 8],
	[-1, -1, -1, -1, -1, -1, -1, -1, 1, 2, 4, 6, 8, 10, 13, 16],
];
const STEP : Array = [
	7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
	50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253,
	279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166,
	1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428,
	4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289,
	16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
];
const MAX_PCM_BYTES : int = 64 * 1024 * 1024;

static func format(flags : int) -> Dictionary :
	return {"codec": flags >> 4, "rate": RATES[(flags >> 2) & 3],
		"wide": (flags & 2) != 0, "channels": 1 + (flags & 1)};

static func event(r : Reader) -> Dictionary :
	var flags : int = r.u8();
	var info : Dictionary = {"stop": (flags & 32) != 0, "no_multiple": (flags & 16) != 0,
		"in_point": r.u32() / 44100.0 if flags & 1 else 0.0,
		"out_point": r.u32() / 44100.0 if flags & 2 else INF,
		"loops": maxi(1, r.u16()) if flags & 4 else 1};
	if (flags & 8) :
		var envelope : PackedVector3Array = PackedVector3Array();
		for point in r.u8() :
			envelope.append(Vector3(r.u32() / 44100.0, r.u16() / 32768.0, r.u16() / 32768.0));
		info.envelope = envelope;
	return info;

static func decode(r : Reader) -> Dictionary :
	var properties : Dictionary = format(r.u8());
	var samples : int = r.u32();
	var delay : int = maxi(0, r.i16()) if properties.codec == 2 else 0;
	var stream : AudioStream;
	if (properties.codec == 1) :
		var data : PackedByteArray = adpcm(r, properties.channels, samples);
		properties.wide = true;
		stream = pcm(properties, data);
	elif (properties.codec == 2) :
		stream = AudioStreamMP3.load_from_buffer(r.bytes(r.remaining()));
	elif (properties.codec in [0, 3]) :
		var bytes_per_frame : int = properties.channels * (2 if properties.wide else 1);
		stream = pcm(properties, r.bytes(mini(samples * bytes_per_frame, r.remaining())));
	if (stream == null) :
		return {};
	return {"stream": stream, "delay": delay / float(properties.rate),
		"length": minf(stream.get_length(), samples / float(properties.rate) + delay / float(properties.rate))};

static func pcm(properties : Dictionary, data : PackedByteArray) -> AudioStreamWAV :
	var frame_bytes : int = properties.channels * (2 if properties.wide else 1);
	if (data.is_empty() || data.size() > MAX_PCM_BYTES || data.size() % frame_bytes != 0) :
		return null;
	var result : AudioStreamWAV = AudioStreamWAV.new();
	result.mix_rate = properties.rate;
	result.stereo = properties.channels == 2;
	result.format = AudioStreamWAV.FORMAT_16_BITS if properties.wide else AudioStreamWAV.FORMAT_8_BITS;
	if (! properties.wide) :
		for i in data.size() :
			data[i] = data[i] ^ 128;
	result.data = data;
	return result;

static func adpcm(r : Reader, channels : int, samples : int) -> PackedByteArray :
	var output : PackedByteArray = PackedByteArray();
	if (samples <= 0 || samples * channels * 2 > MAX_PCM_BYTES) :
		return output;
	# 部分工具链在编码 ADPCM 时按整字节截断尾部，声明的采样数会略多于实际数据。
	# 这种情况下解码到最后完整采样即停止，而不是让整个 DefineSound 标签失败。
	if (r.bits_remaining() < 2) :
		return output;
	var bits : int = r.ub(2) + 2;
	var sign : int = 1 << (bits - 1);
	var index_table : Array = INDEX_DELTA[bits - 2];
	var predictors : PackedInt32Array = PackedInt32Array([0, 0]);
	var indices : PackedInt32Array = PackedInt32Array([0, 0]);
	output.resize(samples * channels * 2);
	var written : int = 0;
	for block in range(0, samples, 4096) :
		if (r.bits_remaining() < 22 * channels) :
			break;
		for channel in channels :
			predictors[channel] = r.sb(16);
			indices[channel] = r.ub(6);
			output.encode_s16((block * channels + channel) * 2, predictors[channel]);
		written = block + 1;
		var truncated : bool = false;
		for sample in range(block + 1, mini(block + 4096, samples)) :
			if (r.bits_remaining() < bits * channels) :
				truncated = true;
				break;
			for channel in channels :
				var index : int = indices[channel];
				var code : int = r.ub(bits);
				var magnitude : int = code & (sign - 1);
				var step : int = STEP[index];
				var delta : int = step >> (bits - 1);
				for i in range(bits - 2, -1, -1) :
					if (magnitude & (1 << i)) :
						delta += step >> (bits - 2 - i);
				predictors[channel] = clampi(predictors[channel] + (-delta if code & sign else delta), -32768, 32767);
				indices[channel] = clampi(index + int(index_table[magnitude]), 0, 88);
				output.encode_s16((sample * channels + channel) * 2, predictors[channel]);
			written = sample + 1;
		if (truncated || r.failed) :
			break;
	output.resize(written * channels * 2);
	return output;
