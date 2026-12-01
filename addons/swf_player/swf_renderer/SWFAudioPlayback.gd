@tool
extends RefCounted;

const MAX_VOICES : int = 64;

var owner : Node;
var voices : Array[Dictionary] = [];
var _finished : Array[int] = [];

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
	if (info.get("stop", false) || sound.is_empty() || sound.get("stream") == null || voices.size() >= MAX_VOICES) :
		return;
	var begin : float = sound.delay + info.get("in_point", 0.0);
	var end : float = minf(sound.length, sound.delay + info.get("out_point", INF));
	if (begin >= end) :
		return;
	var player : AudioStreamPlayer = AudioStreamPlayer.new();
	if (sound.stream is AudioStreamMP3) :
		(sound.stream as AudioStreamMP3).loop = false;
	player.stream = sound.stream;
	player.pitch_scale = maxf(0.01, pitch);
	player.bus = bus;
	owner.add_child(player, false, Node.INTERNAL_MODE_BACK);
	var voice : Dictionary = {"id": id, "channel": int(info.get("channel", -1)), "path": path,
		"player": player, "begin": begin, "end": end,
		"remaining": info.get("loops", 1), "streaming": info.get("streaming", false),
		"envelope": info.get("envelope", PackedVector3Array()),
		"base_volume": clampf(float(info.get("volume", 1.0)), 0.0, 1.0),
		"pan": clampf(float(info.get("pan", 0.0)), -1.0, 1.0),
		"max_volume": clampf(float(info.get("volume", 1.0)), 0.0, 1.0),
		"volume_changes": 0,
		"started_ms": Time.get_ticks_msec(),
		"seen_playing": false};
	voices.append(voice);
	apply_volume(voice, begin);
	player.play(begin);
	voice["seen_playing"] = player.playing;
	if (As3Object.trace_audio) :
		print("ATRACE f=", As3Object.trace_frame, " voice ch=", id, " begin=", begin, " end=", end,
			" loops=", voice.remaining, " len=", sound.get("length", -1.0),
			" playing=", player.playing, " tree=", player.is_inside_tree(),
			" vol=", player.volume_linear, " paused=", player.stream_paused);

## Applies a SoundChannel.soundTransform change (PvZ fades music and SFX this way).
func set_volume(id : int, volume : float, pan : float) -> void :
	var found : bool = false;
	for voice : Dictionary in voices :
		if (voice.id != id) :
			continue;
		found = true;
		voice.base_volume = clampf(volume, 0.0, 1.0);
		voice["max_volume"] = maxf(float(voice.get("max_volume", 0.0)), voice.base_volume);
		voice["volume_changes"] = int(voice.get("volume_changes", 0)) + 1;
		voice.pan = clampf(pan, -1.0, 1.0);
		apply_volume(voice, voice.player.get_playback_position());
	if (!found && As3Object.trace_audio) :
		print("ATRACE vol-miss ch=", id, " vol=", volume);

func update(pitch : float) -> void :
	for index in range(voices.size() - 1, -1, -1) :
		var voice : Dictionary = voices[index];
		var player : AudioStreamPlayer = voice.player;
		if (player.stream_paused) :
			continue;
		player.pitch_scale = maxf(0.01, pitch);
		var position : float = maxf(0.0, player.get_playback_position());
		if (player.playing) :
			voice["seen_playing"] = true;
		var ended : bool = (!player.playing && (bool(voice.get("seen_playing", false)) || position > 0.0)) || position >= voice.end;
		if (!ended && !player.playing
				&& Time.get_ticks_msec() - int(voice.get("started_ms", 0)) > int((voice.end - voice.begin) * 1000.0) + 1000) :
			# Safety net for an audio device that never reports playback (headless).
			ended = true;
		if (ended) :
			voice.remaining -= 1;
			if (voice.remaining > 0) :
				voice["started_ms"] = Time.get_ticks_msec();
				player.play(voice.begin);
				voice["seen_playing"] = player.playing;
			else :
				_finished.append(int(voice.get("channel", -1)));
				remove(index);
		else :
			apply_volume(voice, position);
			if (As3Object.trace_audio && voice.end > 10.0) :
				var ticks : int = int(voice.get("debug_ticks", 0)) + 1;
				voice["debug_ticks"] = ticks;
				if (ticks <= 8) :
					print("ATRACE f=", As3Object.trace_frame, " tick ch=", voice.get("channel", -1),
						" pos=", position, " playing=", player.playing, " paused=", player.stream_paused,
						" vol=", player.volume_linear);

## Positions of all live voices in milliseconds, keyed by channel id.
func positions() -> Dictionary :
	var out : Dictionary = {};
	for voice : Dictionary in voices :
		out[int(voice.get("channel", -1))] = maxf(0.0, voice.player.get_playback_position()) * 1000.0;
	return out;

## Channel ids that finished naturally since the last call (explicit stops and
## pause/clear do not count as `soundComplete`).
func take_finished() -> Array[int] :
	var out : Array[int] = _finished;
	_finished = [];
	return out;

func apply_volume(voice : Dictionary, position : float) -> void :
	var gain : float = 1.0;
	var envelope : PackedVector3Array = voice.envelope;
	if (!envelope.is_empty()) :
		var sample : Vector3 = envelope[0];
		for i in range(1, envelope.size()) :
			var next : Vector3 = envelope[i];
			sample = envelope[i - 1].lerp(next, clampf((position - envelope[i - 1].x)
				/ maxf(0.000001, next.x - envelope[i - 1].x), 0.0, 1.0));
			if (position <= next.x) :
				break;
		gain = (sample.y + sample.z) * 0.5;
	voice.player.volume_linear = clampf(float(voice.get("base_volume", 1.0)), 0.0, 1.0) * gain;

func pause(paused : bool) -> void :
	if (As3Object.trace_audio) :
		print("ATRACE f=", As3Object.trace_frame, " pause=", paused, " voices=", voices.size());
	for index : int in range(voices.size() - 1, -1, -1) :
		var voice : Dictionary = voices[index];
		var long_sound : bool = (float(voice.get("end", 0.0)) - float(voice.get("begin", 0.0))) > 10.0;
		if (paused && int(voice.get("remaining", 1)) <= 1 && !long_sound) :
			# One-shot SFX must not be resurrected minutes later when playback resumes.
			# Looping or long (music) voices pause and continue where they stopped.
			remove(index);
			continue;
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
