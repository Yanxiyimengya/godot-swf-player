@tool
extends RefCounted;

const Sound = preload("SwfSound.gd");
const Reader = preload("SwfReader.gd");

var properties : Dictionary;
var data : PackedByteArray = PackedByteArray();
var frame : int = -1;
var delay : int = 0;

func _init(r : Reader) -> void :
	r.u8();
	properties = Sound.format(r.u8());
	r.u16();
	if (properties.codec == 2 && r.remaining() >= 2) :
		delay = maxi(0, r.i16());

func append(r : Reader, timeline_frame : int) -> void :
	if (frame < 0) :
		frame = timeline_frame;
	var bytes : PackedByteArray;
	if (properties.codec == 2) :
		r.u16();
		r.i16();
		bytes = r.bytes(r.remaining());
	elif (properties.codec == 1) :
		var payload : Reader = Reader.new(r.bytes(r.remaining()));
		var bits : int = payload.ub(2) + 2;
		var channels : int = properties.channels;
		var available : int = payload.data.size() * 8 - 2;
		var packet_bits : int = (22 + 4095 * bits) * channels;
		@warning_ignore("integer_division")
		var blocks : int = available / packet_bits;
		var remaining : int = maxi(0, available - blocks * packet_bits - 22 * channels);
		@warning_ignore("integer_division")
		var samples : int = blocks * 4096 + (1 + remaining / (bits * channels) if available % packet_bits >= 22 * channels else 0);
		payload.bit_offset = 0;
		bytes = Sound.adpcm(payload, channels, samples);
		properties.wide = true;
	elif (properties.codec in [0, 3]) :
		bytes = r.bytes(r.remaining());
	if (data.size() + bytes.size() <= Sound.MAX_PCM_BYTES) :
		data.append_array(bytes);

func finish() -> Dictionary :
	if (data.is_empty()) :
		return {};
	var stream : AudioStream = AudioStreamMP3.load_from_buffer(data) if properties.codec == 2 else Sound.pcm(properties, data);
	if (stream == null) :
		return {};
	return {"stream": stream, "delay": delay / float(properties.rate), "length": stream.get_length()};

