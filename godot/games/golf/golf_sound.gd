class_name GolfSound
extends Node3D
## Sounds of the course (made by tools/make_golf_sounds.py) and spoken lines.

const DIR := "res://games/golf/assets/sounds/%s.wav"
const LANDING := {"sand": "land_sand", "water": "splash", "ice": "land_hard", "rubber": "land_rubber", "object": "knock",
	"mud": "splash", "lava": "fire", "gravel": "land_hard", "golfer": "thud", "creature": "boing", "ball": "land_hard", "ramp": "knock", "portal": "whoosh"}
## Voices to prefer on a Mac, best first, and how to use them: [names, pitch, rate].
const VOICES := {
	"golfer": [["Samantha", "Karen", "Moira", "Tessa"], 1.08, 1.05],
	"golfer_2": [["Daniel", "Rishi", "Albert", "Fred"], 1.0, 1.05],
	"creature": [["Zarvox", "Bad News", "Ralph", "Fred"], 0.8, 0.95],
	"world": [["Ralph", "Fred", "Daniel", "Rishi"], 0.7, 0.85],
}

const FOOTSTEP_DB := -24.0  # felt more than heard

var voices_on := true
var muted := false
## Speak through the game's own mixer instead of the system's voice, so that a
## film has the words and the room stays silent. macOS only.
var to_files := false
var _spoken := 0
var _known_voices := ""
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


## Speak a line with the computer's own voice, if it has one. Returns how long it
## takes where that is known, else 0.
func speak(who: String, text: String) -> float:
	if to_files:
		return _speak_to_file(who, text)
	if muted or not voices_on or not DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH) or DisplayServer.get_name() == "headless":
		return 0.0
	var id := _voice(VOICES[who][0])
	if id != "":
		DisplayServer.tts_speak(text, id, 70, VOICES[who][1], VOICES[who][2])
	return 0.0


## `say` writes the line to a sound file, which is then played like any other sound.
func _speak_to_file(who: String, text: String) -> float:
	if not voices_on or OS.get_name() != "macOS":
		return 0.0
	if _known_voices == "":
		var out: Array = []
		OS.execute("/usr/bin/say", ["-v", "?"], out)
		_known_voices = "\n" + str(out[0] if not out.is_empty() else "") + " "
	var args: PackedStringArray = []
	for n: String in VOICES[who][0]:
		if "\n%s " % n in _known_voices:
			args = ["-v", n]
			break
	_spoken += 1
	var words := ProjectSettings.globalize_path("user://line.txt")
	var sound := ProjectSettings.globalize_path("user://line_%d.wav" % (_spoken % 4))
	var f := FileAccess.open(words, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	args.append_array(["-r", str(int(185 * float(VOICES[who][2]))), "-o", sound, "--file-format=WAVE", "--data-format=LEI16@22050", "-f", words])
	if OS.execute("/usr/bin/say", args) != 0:
		return 0.0
	var stream := AudioStreamWAV.load_from_file(sound)
	if stream == null:
		return 0.0
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.pitch_scale = lerpf(1.0, float(VOICES[who][1]), 0.5)
	p.volume_db = 2.0
	p.finished.connect(p.queue_free)
	add_child(p)
	p.play()
	return stream.get_length() / p.pitch_scale + 0.4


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
