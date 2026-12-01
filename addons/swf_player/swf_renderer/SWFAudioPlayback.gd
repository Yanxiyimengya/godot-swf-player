@tool
extends RefCounted;

const MAX_VOICES : int = 64;

var owner : Node;
var voices : Array[Dictionary] = [];

func _init(node : Node) -> void :
	owner = node;

func event(id : int, sound : Dictionary, info : Dictionary, path : String, pitch : float, bus : StringName) -> void :
	for index in range(voices.size() - 1, -1, -1) :
		var voice : Dictionary = voices[index];
		if (voice.id != id || (info.get("streaming", false) && path != voice.path)) :
			continue;
		if (info.get("stop", false) || info.get("streaming", false)) :
			remove(index);
		elif (info.get("no_multiple", false)) :
			return;
	if (info.get("stop", false) || sound.is_empty() || voices.size() >= MAX_VOICES) :
		return;
	var begin : float = sound.delay + info.get("in_point", 0.0);
	var end : float = minf(sound.length, sound.delay + info.get("out_point", INF));
	if (begin >= end) :
		return;
	var player : AudioStreamPlayer = AudioStreamPlayer.new();
	player.stream = sound.stream;
	player.pitch_scale = maxf(0.01, pitch);
	player.volume_linear = info.get("volume", 1.0);
	player.bus = bus;
	owner.add_child(player, false, Node.INTERNAL_MODE_BACK);
	var voice : Dictionary = {"id": id, "path": path, "player": player, "begin": begin, "end": end,
		"remaining": info.get("loops", 1), "streaming": info.get("streaming", false),
		"envelope": info.get("envelope", PackedVector3Array())};
	voices.append(voice);
	apply_volume(voice, begin);
	player.play(begin);

func update(pitch : float) -> void :
	for index in range(voices.size() - 1, -1, -1) :
		var voice : Dictionary = voices[index];
		var player : AudioStreamPlayer = voice.player;
		if (player.stream_paused) :
			continue;
		player.pitch_scale = maxf(0.01, pitch);
		var position : float = player.get_playback_position();
		if (! player.playing || position >= voice.end) :
			voice.remaining -= 1;
			if (voice.remaining > 0) :
				player.play(voice.begin);
			else :
				remove(index);
		else :
			apply_volume(voice, position);

func apply_volume(voice : Dictionary, position : float) -> void :
	var envelope : PackedVector3Array = voice.envelope;
	if (envelope.is_empty()) :
		return;
	var gain : Vector3 = envelope[0];
	for i in range(1, envelope.size()) :
		var next : Vector3 = envelope[i];
		gain = envelope[i - 1].lerp(next, clampf((position - envelope[i - 1].x)
			/ maxf(0.000001, next.x - envelope[i - 1].x), 0.0, 1.0));
		if (position <= next.x) :
			break;
	voice.player.volume_linear = (gain.y + gain.z) * 0.5;

func pause(paused : bool) -> void :
	for voice : Dictionary in voices :
		voice.player.stream_paused = paused;

func remove(index : int) -> void :
	var player : AudioStreamPlayer = voices[index].player;
	player.stop();
	player.queue_free();
	voices.remove_at(index);

func prune_streams(active : Dictionary) -> void :
	for index in range(voices.size() - 1, -1, -1) :
		var voice : Dictionary = voices[index];
		if (voice.streaming && ! active.has(voice.path)) :
			remove(index);

func clear() -> void :
	for index in range(voices.size() - 1, -1, -1) :
		remove(index);
