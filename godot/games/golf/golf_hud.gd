class_name GolfHud
extends CanvasLayer
## Everything drawn over the course, kept to a few lines. Spoken words go through
## one subtitle lane: a line stays long enough to read, and the next one waits.

const INK := Color(0.97, 0.97, 0.94)
const PANEL := Color(0.04, 0.07, 0.06, 0.62)
const READ_CPS := 13.0      # characters per second a relaxed reader takes in
const READ_MIN_S := 3.5
const NOTE_S := 4.5
const MAX_WAITING := 3     # spoken lines

signal said(text: String)
signal leave_chosen(leave: bool)
signal line_shown(speaker: String, text: String)

var hole := _label(18)
var scores := _label(15)
var sky := _label(16)
var twists := _label(14)
var status := _label(14)
var hint := _label(15)
var note := _label(17)
var club := _label(19)
var journal := _label(14)
var chat := LineEdit.new()
var picture := TextureRect.new()
var meter := Control.new()
var _quit := Button.new()
var _subtitle := _label(20)
var _thought := _label(15)
var _thoughts: Dictionary = {}  # who -> {"text", "left"}
var _card := _label(19)
var _boxes: Dictionary = {}
var _lines: Array[Dictionary] = []
var _line_left := 0.0
var _note_left := 0.0
var _card_left := 0.0
var _history: Array[String] = []
## Meter state, set by the game: planned = 1.0. mark < 0 hides the power mark.
var meter_on := false
var meter_at := 0.0
var meter_mark := -1.0


func _ready() -> void:
	_box("hole", _column([hole, scores]), Control.PRESET_TOP_LEFT)
	_box("sky", _column([sky, twists]), Control.PRESET_TOP_RIGHT)
	_wrap(twists, 250)
	sky.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	twists.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_box("status", status, Control.PRESET_BOTTOM_LEFT)
	_box("thought", _wrap(_thought, 300), Control.PRESET_CENTER_LEFT)
	_box("journal", _wrap(journal, 380), Control.PRESET_CENTER_LEFT)
	picture.custom_minimum_size = Vector2(400, 225)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_box("picture", picture, Control.PRESET_CENTER_RIGHT)
	meter.custom_minimum_size = Vector2(420, 34)
	meter.draw.connect(_draw_meter)
	chat.placeholder_text = "Say something and press Enter"
	chat.custom_minimum_size.x = 520
	chat.max_length = 200
	chat.visible = false
	chat.text_submitted.connect(func(t: String) -> void:
		close_chat()
		if t.strip_edges() != "":
			said.emit(t.strip_edges()))
	var bottom := _column([])
	bottom.alignment = BoxContainer.ALIGNMENT_END
	for part: Array in [["subtitle", _wrap(_subtitle, 640)], ["swing", _column([club, meter])], ["chat", chat], ["note", note], ["hint", hint]]:
		bottom.add_child(_panel(part[0], part[1]))
	add_child(bottom)
	bottom.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 14)
	bottom.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box("card", _wrap(_card, 560), Control.PRESET_CENTER_TOP)
	_box("leave", _leave_question(), Control.PRESET_CENTER)
	for l: Label in [_subtitle, note, club, hint, _card]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for b: String in ["journal", "subtitle", "swing", "note", "card", "chat", "status", "picture", "leave", "thought"]:
		_boxes[b].visible = false


func _process(delta: float) -> void:
	meter.queue_redraw()
	_line_left -= delta
	if _line_left <= 0.0:
		if _lines.is_empty():
			_boxes["subtitle"].visible = false
		else:
			var l: Dictionary = _lines.pop_front()
			_subtitle.text = "%s:  %s" % [l["who"], l["text"]]
			_subtitle.add_theme_color_override("font_color", l["colour"])
			_boxes["subtitle"].visible = true
			_line_left = read_s(l["text"])
			line_shown.emit(l["who"], l["text"])
	for who: String in _thoughts.keys():
		_thoughts[who]["left"] -= delta
		if _thoughts[who]["left"] <= 0.0:
			_thoughts.erase(who)
			_write_thoughts()
	_note_left -= delta
	_boxes["note"].visible = _note_left > 0.0
	if _card_left > 0.0:
		_card_left -= delta
		if _card_left <= 0.0:
			_boxes["card"].visible = false
	_boxes["hint"].visible = hint.text != ""
	_boxes["status"].visible = status.text != ""


static func read_s(text: String) -> float:
	return maxf(READ_MIN_S, 1.2 + text.length() / READ_CPS)


## Queue a spoken line.
func subtitle(who: String, text: String, colour: Color = INK) -> void:
	_lines.append({"who": who, "text": text, "colour": colour})
	if _lines.size() > MAX_WAITING:  # better a line lost than all of them late
		_lines.pop_front()
	remember("%s: “%s”" % [who, text])


## What an AI golfer noted for itself, shown to spectators.
func show_thought(who: String, text: String) -> void:
	_thoughts[who] = {"text": text, "left": clampf(read_s(text) + 1.5, 5.0, 14.0)}
	_write_thoughts()


func _write_thoughts() -> void:
	_thought.text = "\n\n".join(_thoughts.keys().map(func(who: String) -> String: return "%s thinks: %s" % [who, _thoughts[who]["text"]]))
	_boxes["thought"].visible = not _thoughts.is_empty()
	var box: Control = _boxes["thought"]
	box.reset_size()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT, Control.PRESET_MODE_MINSIZE, 14)


func lines_waiting() -> int:
	return _lines.size()


## Keep the spoken line at least as long as its voice needs.
func hold_line(seconds: float) -> void:
	_line_left = maxf(_line_left, seconds)


## One short remark about what just happened; replaces the last one.
func tell(text: String) -> void:
	note.text = text
	_note_left = NOTE_S
	remember(text)


## A card in the middle. seconds = 0 keeps it until dismiss().
func show_card(text: String, seconds: float = 0.0) -> void:
	_card.text = text
	_card_left = seconds
	_boxes["card"].visible = true
	_boxes["card"].size = Vector2.ZERO


func show_sky(text: String, active: String) -> void:
	if sky.text == text and twists.text == active:
		return
	sky.text = text
	twists.text = active
	twists.visible = active != ""
	twists.custom_minimum_size.x = 250 if active != "" else 0
	(_boxes["sky"] as Control).reset_size()
	(_boxes["sky"] as Control).set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 14)


func has_card() -> bool:
	return _boxes["card"].visible


func dismiss() -> void:
	_boxes["card"].visible = false
	_card_left = 0.0


## Everything said and noted, for the map screen.
func remember(text: String) -> void:
	_history.append(text)


func show_journal(on: bool) -> void:
	journal.text = "\n".join(_history.slice(-14))
	_boxes["journal"].visible = on and not _history.is_empty()


func _leave_question() -> Control:
	var ask := _label(20)
	ask.text = "Leave the game? This match can't be continued later."
	var stay := Button.new()
	stay.text = "Keep playing  (Esc)"
	stay.pressed.connect(func() -> void: leave_chosen.emit(false))
	_quit.text = "Leave"
	_quit.pressed.connect(func() -> void: leave_chosen.emit(true))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	for b: Button in [stay, _quit]:
		b.focus_mode = Control.FOCUS_NONE  # a stray Space or Enter must not press one
		b.custom_minimum_size = Vector2(180, 40)
		row.add_child(b)
	return _column([ask, row])


func ask_to_leave(on: bool) -> void:
	_boxes["leave"].visible = on


func is_asking_to_leave() -> bool:
	return _boxes["leave"].visible


## A picture in the corner, for instance what somebody else sees. null hides it.
func show_picture(what: Texture2D) -> void:
	picture.texture = what
	_boxes["picture"].visible = what != null


func has_picture() -> bool:
	return _boxes["picture"].visible


func show_swing(on: bool) -> void:
	_boxes["swing"].visible = on


func open_chat() -> void:
	chat.visible = true
	_boxes["chat"].visible = true
	chat.text = ""
	chat.grab_focus()


func close_chat() -> void:
	chat.release_focus()
	chat.visible = false
	_boxes["chat"].visible = false


func _draw_meter() -> void:
	var w := meter.size.x
	var y := 8.0
	var h := 18.0
	var zero := w * 0.12
	var one := w * 0.82
	meter.draw_rect(Rect2(0, y, w, h), Color(0, 0, 0, 0.55))
	var sweet := (one - zero) * 0.05
	meter.draw_rect(Rect2(one - sweet, y, sweet * 2, h), Color(0.35, 0.75, 0.4, 0.8))
	meter.draw_rect(Rect2(zero - sweet, y, sweet * 2, h), Color(0.35, 0.65, 0.9, 0.8))
	if meter_mark >= 0.0:
		var m := lerpf(zero, one, meter_mark)
		meter.draw_rect(Rect2(m - 2, y - 5, 4, h + 10), Color(1, 0.85, 0.3))
	if meter_on:
		var x := lerpf(zero, one, meter_at)
		meter.draw_rect(Rect2(x - 2, y - 3, 4, h + 6), Color.WHITE)


static func _label(size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", INK)
	return l


static func _wrap(l: Label, width: float) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = width
	return l


static func _column(items: Array) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	for i: Control in items:
		v.add_child(i)
	return v


func _panel(id: String, inner: Control) -> PanelContainer:
	var p := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.set_corner_radius_all(8)
	style.set_content_margin_all(10)
	style.content_margin_left = 14
	style.content_margin_right = 14
	p.add_theme_stylebox_override("panel", style)
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.add_child(inner)
	_boxes[id] = p
	return p


func _box(id: String, inner: Control, preset: Control.LayoutPreset) -> void:
	var p := _panel(id, inner)
	add_child(p)
	p.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, 14)
	p.grow_horizontal = {Control.PRESET_TOP_LEFT: Control.GROW_DIRECTION_END, Control.PRESET_BOTTOM_LEFT: Control.GROW_DIRECTION_END,
		Control.PRESET_CENTER_LEFT: Control.GROW_DIRECTION_END, Control.PRESET_TOP_RIGHT: Control.GROW_DIRECTION_BEGIN, Control.PRESET_CENTER_RIGHT: Control.GROW_DIRECTION_BEGIN}.get(preset, Control.GROW_DIRECTION_BOTH)
	p.grow_vertical = {Control.PRESET_BOTTOM_LEFT: Control.GROW_DIRECTION_BEGIN, Control.PRESET_CENTER_RIGHT: Control.GROW_DIRECTION_BOTH, Control.PRESET_CENTER_LEFT: Control.GROW_DIRECTION_BOTH}.get(preset, Control.GROW_DIRECTION_END)
