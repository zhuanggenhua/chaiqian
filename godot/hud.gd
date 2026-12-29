extends CanvasLayer
## The simulation owns all state, including the active charge and tool toggles.
signal action(key: String)

const ACTIVE: Color = Color("#ffb74d")
const TEXT: Color = Color("#f6f9ff")
const MUTED: Color = Color("#c8d7e8")
const OKAY: Color = Color("#76e0c2")
const CAUTION: Color = Color("#ff8172")

@onready var _modes: Array[Button] = [$Console/Light, $Console/Normal, $Console/Heavy]
@onready var _status: Label = $Console/Status
@onready var _count: Label = $Console/Count
@onready var _undo: Button = $Console/Undo
@onready var _level: Label = $Monitor/Level
@onready var _margin: Label = $Monitor/Margin
@onready var _removed: Label = $Monitor/Removed
@onready var _bodies: Label = $Monitor/Bodies
@onready var _fps: Label = $Tools/Fps
@onready var _fps_dot: Control = $Tools/FpsDot
@onready var _slow: Button = $Tools/Slow
@onready var _frame: Button = $Tools/Frame
var _last_mode: int = -1

func _on_button(key: String) -> void:
	action.emit(key)

func set_hud(on: bool) -> void:
	visible = on

func _toggle(button: Button, active: bool) -> void:
	button.set_pressed_no_signal(active)
	var icon: Control = button.get_node("Icon")
	var color: Color = ACTIVE if active else MUTED
	if icon.modulate != color:
		var label: Label = button.get_node("Word")
		label.add_theme_color_override(&"font_color", ACTIVE if active else TEXT)
		icon.modulate = color

func update_panel(data: Dictionary) -> void:
	var mode: int = data.get("mode", 1)
	var count: int = data.get("count", 0)
	var margin: float = data.get("margin", 0.0)
	var level: int = data.get("level", 1)
	var fps: float = data.get("fps", 0.0)
	for i: int in _modes.size():
		var button: Button = _modes[i]
		button.set_pressed_no_signal(i == mode)
		if _last_mode == mode:
			continue
		var word: Label = button.get_node("Word")
		var digit: Label = button.get_node("Number/Digit")
		word.add_theme_color_override(&"font_color", ACTIVE if i == mode else TEXT)
		digit.add_theme_color_override(&"font_color", ACTIVE if i == mode else MUTED)
	_last_mode = mode
	_toggle(_slow, data.get("slow", false))
	_toggle(_frame, data.get("frame", false))
	_level.text = "%02d F" % level if level > 0 else "—"
	_margin.text = "%+.1f%%" % margin if level > 0 else "—"
	if data.has("cross"):
		_level.text = str(data.cross)
		_margin.text = _number(int(data.loss))
	var reserve_color: Color = CAUTION if margin < 0.0 or data.get("loss",0)>0 else OKAY
	if _margin.get_theme_color(&"font_color") != reserve_color:
		_margin.add_theme_color_override(&"font_color", reserve_color)
	_removed.text = _number(int(data.get("voxels", 0)))
	_bodies.text = str(data.get("bodies", 0))
	_fps.text = "%d FPS" % roundi(fps) if fps > 0.0 else "— FPS"
	_fps_dot.modulate = MUTED if fps <= 0.0 else (OKAY if fps >= 50.0 else (ACTIVE if fps >= 30.0 else CAUTION))
	_count.text = "布点  %d / 8" % count
	_status.text = data.get("status", "")
	_undo.disabled = count == 0
	_undo.modulate.a = 0.50 if _undo.disabled else 1.0

func _number(value: int) -> String:
	var digits: String = str(value)
	for i: int in range(digits.length() - 3, 0, -3):
		digits = digits.insert(i, ",")
	return digits
