class_name GolfSound
extends Node3D
## Sounds of the course (made by tools/make_golf_sounds.py) and spoken lines.

const DIR := "res://games/golf/assets/sounds/%s.wav"
const LANDING := {"sand": "land_sand", "water": "splash", "ice": "land_hard", "rubber": "land_rubber", "object": "knock"}
## Voices to prefer on a Mac, best first, and how to use them: [names, pitch, rate].
const VOICES := {
	"golfer": [["Samantha", "Karen", "Moira", "Tessa"], 1.08, 1.05],
	"world": [["Daniel", "Ralph", "Fred", "Rishi"], 0.7, 0.85],
}

const FOOTSTEP_DB := -24.0  # felt more than heard

var voices_on := true
var muted := false
var _wind := AudioStreamPlayer.new()
var _birds := AudioStreamPlayer.new()
var _loaded: Dictionary = {}


func _ready() -> void:
	for p: Array in [[_wind, "wind", -22.0], [_birds, "birds", -20.0]]:
		var player: AudioStreamPlayer = p[0]
		var s := _stream(p[1]).duplicate() as AudioStreamWAV
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_end = int(s.get_length() * s.mix_rate)
		player.stream = s
		player.volume_db = p[2]
		add_child(player)
		player.play()


func set_wind(mps: float) -> void:
	_wind.volume_db = lerpf(-26.0, -6.0, clampf(mps / 16.0, 0.0, 1.0))


## A sound at a place, or everywhere when no place is given.
func play(what: String, at: Vector3 = Vector3.INF, volume_db: float = 0.0, pitch: float = 1.0) -> void:
	var p: Node
	if at == Vector3.INF:
		var flat := AudioStreamPlayer.new()
		flat.volume_db = volume_db
		flat.pitch_scale = pitch
		flat.stream = _stream(what)
		flat.finished.connect(flat.queue_free)
		p = flat
	else:
		var here := AudioStreamPlayer3D.new()
		here.volume_db = volume_db
		here.pitch_scale = pitch
		here.unit_size = 12.0
		here.max_distance = 260.0
		here.stream = _stream(what)
		here.position = at
		here.finished.connect(here.queue_free)
		p = here
	add_child(p)
	p.call("play")


func hit(club: String, power: float, at: Vector3) -> void:
	var what: String = {"driver": "hit_driver", "putter": "hit_putter"}.get(club, "hit_iron")
	play(what, at, lerpf(-9.0, 3.0, power), randf_range(0.96, 1.04))


func land(on: String, speed: float, at: Vector3) -> void:
	play(LANDING.get(on, "land_grass"), at, clampf(-14.0 + speed * 0.7, -14.0, 5.0), randf_range(0.93, 1.07))


func footstep(at: Vector3) -> void:
	play("step_%d" % randi_range(1, 3), at, FOOTSTEP_DB, randf_range(0.9, 1.1))


## Speak a line with the computer's own voice, if it has one.
func speak(who: String, text: String) -> void:
	if muted or not voices_on or not DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH) or DisplayServer.get_name() == "headless":
		return
	var id := _voice(VOICES[who][0])
	if id != "":
		DisplayServer.tts_speak(text, id, 70, VOICES[who][1], VOICES[who][2])


func hush() -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		DisplayServer.tts_stop()


func _voice(names: Array) -> String:
	if not ProjectSettings.get_setting_with_override("audio/general/text_to_speech"):
		return ""
	for n: String in names:
		for v: Dictionary in DisplayServer.tts_get_voices():
			if str(v["name"]).begins_with(n) and str(v["language"]).begins_with("en"):
				return v["id"]
	var any := DisplayServer.tts_get_voices_for_language("en")
	return any[0] if not any.is_empty() else ""


func _stream(what: String) -> AudioStream:
	if not _loaded.has(what):
		_loaded[what] = load(DIR % what)
	return _loaded[what]
