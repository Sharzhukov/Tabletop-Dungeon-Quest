class_name AudioFx
extends Node

var _players: Dictionary = {}
var master_volume: float = 0.85
var sfx_volume: float = 0.85
var ui_volume: float = 0.80
var music_volume: float = 0.45
var _ambient_player: AudioStreamPlayer
var _ambient_phase: float = 0.0


func _ready() -> void:
	_create_tone_stream("ui_click", 520.0, 680.0, 0.065, 0.25)
	_create_tone_stream("card_pick", 380.0, 620.0, 0.09, 0.28)
	_create_tone_stream("tile_place", 160.0, 110.0, 0.16, 0.40)
	_create_tone_stream("step", 240.0, 190.0, 0.08, 0.28)
	_create_tone_stream("combat_start", 220.0, 440.0, 0.24, 0.36)
	_create_tone_stream("victory", 440.0, 880.0, 0.28, 0.34)
	_create_tone_stream("error", 210.0, 145.0, 0.16, 0.32)
	_create_tone_stream("turn_bell", 660.0, 990.0, 0.20, 0.30)
	_setup_ambient_drone()


func apply_volumes(master_v: float, music_v: float, ui_v: float, sfx_v: float) -> void:
	master_volume = clampf(master_v, 0.0, 1.0)
	music_volume = clampf(music_v, 0.0, 1.0)
	ui_volume = clampf(ui_v, 0.0, 1.0)
	sfx_volume = clampf(sfx_v, 0.0, 1.0)
	if _ambient_player != null:
		var amb_lin := master_volume * music_volume * 0.12
		_ambient_player.volume_db = linear_to_db(maxf(0.0001, amb_lin))


func play_ui(cue: String = "ui_click") -> void:
	_play(cue, master_volume * ui_volume)


func play_sfx(cue: String) -> void:
	_play(cue, master_volume * sfx_volume)


func _play(cue: String, gain: float) -> void:
	if gain <= 0.001 or not _players.has(cue):
		return
	var p: AudioStreamPlayer = _players[cue]
	p.volume_db = linear_to_db(clampf(gain, 0.0001, 1.0))
	p.play()


func _create_tone_stream(cue: String, freq_start: float, freq_end: float, duration_sec: float, amp: float) -> void:
	var mix_rate := 22050
	var frames := maxi(1, int(duration_sec * float(mix_rate)))
	var data := PackedByteArray()
	data.resize(frames * 2)

	var phase := 0.0
	for i in range(frames):
		var t := float(i) / float(frames)
		var freq := lerpf(freq_start, freq_end, t)
		var env := sin(t * PI) * (1.0 - t * 0.45)
		phase += TAU * freq / float(mix_rate)
		var sample := (sin(phase) * 0.75 + sin(phase * 2.0) * 0.25) * amp * env
		var pcm := clampi(int(sample * 32767.0), -32768, 32767)
		data.encode_s16(i * 2, pcm)

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = mix_rate
	wav.stereo = false
	wav.data = data

	var player := AudioStreamPlayer.new()
	player.stream = wav
	add_child(player)
	_players[cue] = player


func _setup_ambient_drone() -> void:
	# Gentle warm tabletop room ambience loop (2 seconds seamless chord)
	var mix_rate := 22050
	var duration_sec := 2.0
	var frames := int(duration_sec * float(mix_rate))
	var data := PackedByteArray()
	data.resize(frames * 2)

	for i in range(frames):
		var t := float(i) / float(mix_rate)
		# Integer-cycle frequencies over 2.0s for seamless looping (110Hz A2, 165Hz E3, 220Hz A3)
		var s := sin(TAU * 110.0 * t) * 0.45 + sin(TAU * 165.0 * t) * 0.30 + sin(TAU * 220.0 * t) * 0.18
		var pcm := clampi(int(s * 0.22 * 32767.0), -32768, 32767)
		data.encode_s16(i * 2, pcm)

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = mix_rate
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = frames
	wav.data = data

	_ambient_player = AudioStreamPlayer.new()
	_ambient_player.stream = wav
	add_child(_ambient_player)
	apply_volumes(master_volume, music_volume, ui_volume, sfx_volume)
	if DisplayServer.get_name() != "headless":
		_ambient_player.play()
