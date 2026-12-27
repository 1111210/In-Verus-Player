extends Control

## 两个独立滑块的范围滑条：只负责数值、拖动与绘制，不持有谱面或音频状态。
## 两端都落在同一时间轴 [min_value, max_value] 上，始终保证 low_value <= high_value。

signal range_changed(low: float, high: float)

const HANDLE_RADIUS := 9.0
const TRACK_HEIGHT := 6.0
const ACTIVE_COLOR := Color(0.42, 0.82, 1.0)
const TRACK_COLOR := Color(0.28, 0.31, 0.39)
const DISABLED_COLOR := Color(0.38, 0.40, 0.46)
const HANDLE_FILL := Color(0.93, 0.96, 1.0)
const HANDLE_CORE := Color(0.12, 0.16, 0.24)

var min_value: float = 0.0
var max_value: float = 1.0
var step: float = 0.1
var low_value: float = 0.0
var high_value: float = 1.0

var _editable: bool = true
var editable: bool:
	get:
		return _editable
	set(value):
		if _editable == value:
			return
		_editable = value
		_active_handle = -1
		focus_mode = Control.FOCUS_ALL if _editable else Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND \
			if _editable else Control.CURSOR_ARROW
		queue_redraw()

var _active_handle: int = -1
var _focused_handle: int = 0


func _ready() -> void:
	custom_minimum_size = Vector2(240.0, 34.0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL if _editable else Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND \
		if _editable else Control.CURSOR_ARROW
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	resized.connect(queue_redraw)
	queue_redraw()


## 设置时间轴与步长。reset 为 true 时选择整段范围，否则保留原值并夹到新边界内。
func configure(new_min: float, new_max: float, new_step: float, reset: bool = true) -> void:
	var lo := minf(new_min, new_max)
	var hi := maxf(new_min, new_max)
	step = maxf(1e-6, absf(new_step))
	min_value = lo
	max_value = maxf(hi, lo + step)
	if reset:
		low_value = min_value
		high_value = max_value
	else:
		var previous_low := clampf(low_value, min_value, max_value)
		var previous_high := clampf(high_value, min_value, max_value)
		low_value = _snap(previous_low)
		high_value = _snap(previous_high)
		if high_value < low_value:
			var swapped := low_value
			low_value = high_value
			high_value = swapped
	queue_redraw()


## 以程序方式写入范围；可选是否发出 range_changed。越界值会被夹到时间轴内，逆序会交换。
func set_values(low: float, high: float, notify: bool = true) -> void:
	var new_low := _snap(clampf(low, min_value, max_value))
	var new_high := _snap(clampf(high, min_value, max_value))
	if new_high < new_low:
		var swapped := new_low
		new_low = new_high
		new_high = swapped
	_assign(new_low, new_high, notify)


func is_whole_range() -> bool:
	return absf(low_value - min_value) <= step * 0.5 \
		and absf(high_value - max_value) <= step * 0.5


func _snap(value: float) -> float:
	var snapped_value := min_value + roundf((value - min_value) / step) * step
	return clampf(snapped_value, min_value, max_value)


func _assign(new_low: float, new_high: float, notify: bool) -> void:
	if absf(new_low - low_value) <= 1e-9 and absf(new_high - high_value) <= 1e-9:
		return
	low_value = new_low
	high_value = new_high
	queue_redraw()
	if notify:
		range_changed.emit(low_value, high_value)


func _track_margin() -> float:
	return HANDLE_RADIUS + 2.0


func _value_to_x(value: float) -> float:
	var left := _track_margin()
	var right := maxf(left, size.x - _track_margin())
	var span := maxf(1e-9, max_value - min_value)
	return left + clampf((value - min_value) / span, 0.0, 1.0) * (right - left)


func _x_to_value(x: float) -> float:
	var left := _track_margin()
	var right := maxf(left, size.x - _track_margin())
	var ratio := clampf((x - left) / maxf(1e-9, right - left), 0.0, 1.0)
	return min_value + ratio * (max_value - min_value)


func _nearest_handle(x: float) -> int:
	var low_x := _value_to_x(low_value)
	var high_x := _value_to_x(high_value)
	var low_distance := absf(x - low_x)
	var high_distance := absf(x - high_x)
	if absf(low_distance - high_distance) <= 0.5:
		return 0 if x < low_x else 1
	return 0 if low_distance < high_distance else 1


func _drag_handle_to(handle: int, x: float) -> void:
	var value := _snap(_x_to_value(x))
	if handle == 0:
		_assign(minf(value, high_value), high_value, true)
	else:
		_assign(low_value, maxf(value, low_value), true)


func _gui_input(event: InputEvent) -> void:
	if not _editable:
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed:
			_active_handle = _nearest_handle(button.position.x)
			_focused_handle = _active_handle
			if is_inside_tree():
				grab_focus()
			_drag_handle_to(_active_handle, button.position.x)
			queue_redraw()
		else:
			_active_handle = -1
		accept_event()
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _active_handle >= 0 and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			_drag_handle_to(_active_handle, motion.position.x)
			accept_event()
	elif event is InputEventKey:
		var key_event := event as InputEventKey
		if not key_event.pressed:
			return
		var delta := 0.0
		if key_event.is_action_pressed("ui_left"):
			delta = -step
		elif key_event.is_action_pressed("ui_right"):
			delta = step
		elif key_event.keycode == KEY_HOME:
			_active_handle = _focused_handle
			_drag_handle_to(_focused_handle, _track_margin())
			accept_event()
			return
		elif key_event.keycode == KEY_END:
			_active_handle = _focused_handle
			_drag_handle_to(_focused_handle, size.x - _track_margin())
			accept_event()
			return
		else:
			return
		if key_event.shift_pressed:
			delta *= 10.0
		var current := low_value if _focused_handle == 0 else high_value
		var target := current + delta
		var left := _track_margin()
		var right := maxf(left, size.x - _track_margin())
		var span := maxf(1e-9, max_value - min_value)
		var x := left + (clampf(target, min_value, max_value) - min_value) / span * (right - left)
		_drag_handle_to(_focused_handle, x)
		accept_event()


func _draw() -> void:
	var center_y := size.y * 0.5
	var left := _track_margin()
	var right := maxf(left, size.x - _track_margin())
	var low_x := _value_to_x(low_value)
	var high_x := _value_to_x(high_value)
	var base_color := TRACK_COLOR if _editable else DISABLED_COLOR
	var active_color := ACTIVE_COLOR if _editable else DISABLED_COLOR
	draw_line(Vector2(left, center_y), Vector2(right, center_y),
		base_color, TRACK_HEIGHT, true)
	if high_x > low_x + 0.5:
		draw_line(Vector2(low_x, center_y), Vector2(high_x, center_y),
			active_color, TRACK_HEIGHT, true)
	for index in 2:
		var handle_x := low_x if index == 0 else high_x
		var center := Vector2(handle_x, center_y)
		if has_focus() and _focused_handle == index:
			draw_arc(center, HANDLE_RADIUS + 3.0, 0.0, TAU, 28,
				ACTIVE_COLOR if _editable else DISABLED_COLOR, 2.0, true)
		draw_circle(center, HANDLE_RADIUS, active_color)
		draw_circle(center, HANDLE_RADIUS - 2.5, HANDLE_FILL if _editable else base_color)
		draw_circle(center, 2.2, HANDLE_CORE if _editable else base_color)
