extends CanvasLayer
## On-screen prompt ("[E] Sit  [R] Lie down"), short messages, and the controls cheat sheet.

const KEYS := ["E", "R", "F"]
const HELP := """[b]Flat World[/b]
WASD  walk     Shift  run
Mouse  look (click to capture, Esc to release, or hold right button)
Wheel  zoom     V  first / third person
E R F  actions shown at the bottom
1 Wave   2 Stretch   3 Think   4 Dance   5 Sit on the floor
H  hide this help"""

var prompt: RichTextLabel
var msg: Label
var help: RichTextLabel
var msg_tween: Tween


func _ready() -> void:
	prompt = _rich(Vector2(0, -90), Control.PRESET_CENTER_BOTTOM, 22)
	prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg = Label.new()
	msg.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	msg.position.y = 30
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.add_theme_font_size_override("font_size", 22)
	msg.add_theme_color_override("font_outline_color", Color.BLACK)
	msg.add_theme_constant_override("outline_size", 6)
	msg.grow_horizontal = Control.GROW_DIRECTION_BOTH
	add_child(msg)
	help = _rich(Vector2(16, 16), Control.PRESET_TOP_LEFT, 16)
	help.text = HELP
	help.size = Vector2(560, 200)


func _rich(pos: Vector2, preset: int, font: int) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.add_theme_font_size_override("normal_font_size", font)
	l.add_theme_font_size_override("bold_font_size", font + 2)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	l.set_anchors_and_offsets_preset(preset)
	l.size = Vector2(900, 40)
	l.position += pos
	if preset == Control.PRESET_CENTER_BOTTOM:
		l.position.x -= 450
	return l


func set_prompt(title: String, actions: Array) -> void:
	if actions.is_empty():
		prompt.text = ""
		return
	var parts := []
	for i in min(actions.size(), KEYS.size()):
		parts.append("[color=#ffd479][b]%s[/b][/color] %s" % [KEYS[i], actions[i].label])
	var head := ("[color=#bbbbbb]%s[/color]\n" % title) if title != "" else ""
	prompt.text = "[center]" + head + "    ".join(parts) + "[/center]"


func message(text: String) -> void:
	msg.text = text
	msg.modulate.a = 1.0
	if msg_tween:
		msg_tween.kill()
	msg_tween = create_tween()
	msg_tween.tween_interval(3.0)
	msg_tween.tween_property(msg, "modulate:a", 0.0, 0.8)


func toggle_help() -> void:
	help.visible = not help.visible
