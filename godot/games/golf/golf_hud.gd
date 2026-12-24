class_name GolfHud
extends CanvasLayer
## Everything drawn over the course: scores, wind, laws, messages, the swing meter.

const FEED_LINES := 7
const INK := Color(0.95, 0.96, 0.93)
const PANEL := Color(0.05, 0.08, 0.07, 0.72)

signal said(text: String)

var hole := _label(15)
var scores := _label(15)
var sky := _label(15)
var laws := _label(14)
var feed := _label(14)
var banner := _label(22)
var hint := _label(14)
var club := _label(20)
var status := _label(14)
var chat := LineEdit.new()
var meter := Control.new()
var second := TextureRect.new()
var _second_box: PanelContainer
var _swing_box: PanelContainer
var _feed: Array[String] = []
var _banner_until := 0
## Meter state, set by the game: planned = 1.0. mark < 0 hides the power mark.
var meter_on := false
var meter_at := 0.0
var meter_mark := -1.0


func _ready() -> void:
	_box(_column([hole, scores]), Control.PRESET_TOP_LEFT)
	_box(_column([sky, laws]), Control.PRESET_TOP_RIGHT)
	_box(_column([status, feed]), Control.PRESET_BOTTOM_LEFT)
	laws.custom_minimum_size.x = 270
	laws.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feed.custom_minimum_size.x = 300
	feed.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meter.custom_minimum_size = Vector2(420, 34)
	meter.draw.connect(_draw_meter)
	chat.placeholder_text = "Say something, then press Enter. Everyone hears it with your next swing."
	chat.visible = false
	chat.custom_minimum_size.x = 420
	chat.text_submitted.connect(func(t: String) -> void:
		close_chat()
		if t.strip_edges() != "":
			said.emit(t.strip_edges()))
	club.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_swing_box = _box(_column([club, meter, chat, hint]), Control.PRESET_CENTER_BOTTOM)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	banner.custom_minimum_size.x = 520
	_box(banner, Control.PRESET_CENTER_TOP)
	second.custom_minimum_size = Vector2(360, 216)
	second.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_second_box = _box(second, Control.PRESET_BOTTOM_RIGHT)
	_second_box.visible = false
	_swing_box.visible = false
	(banner.get_parent().get_parent() as Control).visible = false


func _process(_delta: float) -> void:
	meter.queue_redraw()
	(banner.get_parent().get_parent() as Control).visible = Time.get_ticks_msec() < _banner_until


func show_swing(on: bool) -> void:
	_swing_box.visible = on


func line(text: String) -> void:
	_feed.append(text)
	if _feed.size() > FEED_LINES:
		_feed.pop_front()
	feed.text = "\n".join(_feed)


func announce(text: String, seconds: float = 4.0) -> void:
	banner.text = text
	_banner_until = Time.get_ticks_msec() + int(seconds * 1000)


func show_second(texture: Texture2D) -> void:
	second.texture = texture
	_second_box.visible = texture != null


func open_chat() -> void:
	chat.visible = true
	chat.text = ""
	chat.grab_focus()


func close_chat() -> void:
	chat.release_focus()
	chat.visible = false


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


static func _column(items: Array) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	for i: Control in items:
		v.add_child(i)
	return v


func _box(inner: Control, preset: Control.LayoutPreset) -> PanelContainer:
	var p := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	p.add_theme_stylebox_override("panel", style)
	var m := MarginContainer.new()
	m.add_child(inner)
	p.add_child(m)
	add_child(p)
	p.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, 14)
	p.grow_horizontal = {Control.PRESET_TOP_LEFT: Control.GROW_DIRECTION_END, Control.PRESET_BOTTOM_LEFT: Control.GROW_DIRECTION_END,
		Control.PRESET_TOP_RIGHT: Control.GROW_DIRECTION_BEGIN, Control.PRESET_BOTTOM_RIGHT: Control.GROW_DIRECTION_BEGIN}.get(preset, Control.GROW_DIRECTION_BOTH)
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN if preset in [Control.PRESET_BOTTOM_LEFT, Control.PRESET_CENTER_BOTTOM, Control.PRESET_BOTTOM_RIGHT] else Control.GROW_DIRECTION_END
	return p
