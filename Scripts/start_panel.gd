extends PanelContainer

## 开始与练习面板：谱面选择入口、倍速、自动播放、练习模式与范围滑条、试听按钮。
## 只维护表单控件与可用状态，发出请求信号由 GameUI 门面和 GameMain 处理业务。

signal choose_chart_requested()
signal settings_requested()
signal start_requested()
signal practice_mode_changed(enabled: bool)
signal practice_range_changed(start_sec: float, end_sec: float)
signal preview_pressed()

const SETTINGS = preload("res://Scripts/settings_store.gd")
const PRACTICE_RANGE_SLIDER = preload("res://Scripts/practice_range_slider.gd")
const UI_BUILDER = preload("res://Scripts/ui_builder.gd")

const PRACTICE_RATE_MIN := SETTINGS.PRACTICE_RATE_MIN
const PRACTICE_RATE_MAX := SETTINGS.PRACTICE_RATE_MAX
const PRACTICE_RATE_STEP := 0.01
const PRACTICE_RANGE_STEP := 0.1

var _practice_rate_input: SpinBox
var _autoplay_check: CheckBox
var _practice_mode_check: CheckBox
var _practice_range_slider
var _practice_range_title: Label
var _practice_range_detail: Label
var _practice_range_hint: Label
var _preview_button: Button
var _start_button: Button
var _settings_button: Button
var _hint_label: Label
var _practice_chart_ready: bool = false
var _preview_playing: bool = false


func _ready() -> void:
	var box := UI_BUILDER.make_panel(self, "StartPanel", "In Verus Player",
		"选择谱面后开始")
	var choose := Button.new()
	choose.text = "选择谱面…"
	choose.pressed.connect(func(): choose_chart_requested.emit())
	UI_BUILDER.add_row(box, "谱面", choose)

	_practice_rate_input = SpinBox.new()
	_practice_rate_input.min_value = PRACTICE_RATE_MIN
	_practice_rate_input.max_value = PRACTICE_RATE_MAX
	_practice_rate_input.step = PRACTICE_RATE_STEP
	_practice_rate_input.value = SETTINGS.DEFAULT_PRACTICE_RATE
	_practice_rate_input.suffix = " ×"
	UI_BUILDER.add_row(box, "倍速练习", _practice_rate_input)

	_autoplay_check = CheckBox.new()
	_autoplay_check.text = "自动播放"
	box.add_child(_autoplay_check)

	_practice_mode_check = CheckBox.new()
	_practice_mode_check.text = "练习模式"
	box.add_child(_practice_mode_check)

	var practice_box := VBoxContainer.new()
	practice_box.name = "PracticeRangeBox"
	practice_box.add_theme_constant_override("separation", 4)
	box.add_child(practice_box)

	var practice_header := HBoxContainer.new()
	practice_header.add_theme_constant_override("separation", 12)
	practice_box.add_child(practice_header)
	_practice_range_title = Label.new()
	_practice_range_title.text = "练习范围"
	practice_header.add_child(_practice_range_title)
	_practice_range_detail = Label.new()
	_practice_range_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_practice_range_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	practice_header.add_child(_practice_range_detail)

	_practice_range_slider = PRACTICE_RANGE_SLIDER.new()
	_practice_range_slider.name = "PracticeRangeSlider"
	_practice_range_slider.tooltip_text = "拖动两个滑块选择练习的起止时间"
	practice_box.add_child(_practice_range_slider)

	var practice_footer := HBoxContainer.new()
	practice_footer.add_theme_constant_override("separation", 12)
	practice_box.add_child(practice_footer)
	_practice_range_hint = Label.new()
	_practice_range_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_practice_range_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_practice_range_hint.add_theme_font_size_override("font_size", 12)
	practice_footer.add_child(_practice_range_hint)
	_preview_button = Button.new()
	_preview_button.text = "试听"
	_preview_button.custom_minimum_size = Vector2(112.0, 0.0)
	practice_footer.add_child(_preview_button)

	_settings_button = Button.new()
	_settings_button.text = "设置"
	_settings_button.pressed.connect(func(): settings_requested.emit())
	box.add_child(_settings_button)

	_start_button = Button.new()
	_start_button.text = "开始游戏"
	_start_button.disabled = true
	_start_button.pressed.connect(func(): start_requested.emit())
	box.add_child(_start_button)

	var quit_button := Button.new()
	quit_button.text = "退出游戏"
	quit_button.pressed.connect(func(): get_tree().quit())
	box.add_child(quit_button)

	_hint_label = Label.new()
	_hint_label.text = ""
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.add_theme_font_size_override("font_size", 12)
	box.add_child(_hint_label)

	_practice_mode_check.toggled.connect(_on_practice_mode_toggled)
	_practice_range_slider.range_changed.connect(_on_practice_range_changed)
	_preview_button.pressed.connect(func(): preview_pressed.emit())
	_refresh_practice_range_labels()
	_refresh_practice_controls()


func practice_rate() -> float:
	return float(_practice_rate_input.value)


func autoplay_enabled() -> bool:
	return _autoplay_check.button_pressed


func practice_mode_enabled() -> bool:
	return _practice_mode_check.button_pressed


func practice_range_ready() -> bool:
	return _practice_chart_ready


func practice_range() -> Vector2:
	return Vector2(float(_practice_range_slider.low_value),
		float(_practice_range_slider.high_value))


func practice_range_max() -> float:
	return float(_practice_range_slider.max_value)


func set_chart_info(text: String, ok: bool) -> void:
	_start_button.disabled = not ok
	if not ok:
		clear_practice_range()
	print("[谱面] ", text)


func set_hint(text: String) -> void:
	_hint_label.text = text


func set_preview_playing(active: bool) -> void:
	_preview_playing = active
	_preview_button.text = "停止试听" if active else "试听"


func is_preview_playing() -> bool:
	return _preview_playing


func configure_practice_range(duration_sec: float, reset: bool = true) -> void:
	var safe_duration := maxf(0.0, duration_sec) if is_finite(duration_sec) else 0.0
	var max_sec := maxf(PRACTICE_RANGE_STEP,
		ceilf(safe_duration / PRACTICE_RANGE_STEP - 1e-6) * PRACTICE_RANGE_STEP)
	_practice_chart_ready = true
	_practice_range_slider.configure(0.0, max_sec, PRACTICE_RANGE_STEP, reset)
	_refresh_practice_range_labels()
	_refresh_practice_controls()


func clear_practice_range() -> void:
	_practice_chart_ready = false
	_practice_range_slider.configure(0.0, PRACTICE_RANGE_STEP, PRACTICE_RANGE_STEP, true)
	_practice_range_slider.set_values(0.0, 0.0, false)
	_refresh_practice_range_labels()
	_refresh_practice_controls()


static func format_range_time(seconds: float) -> String:
	var tenths := int(round(maxf(0.0, seconds) * 10.0))
	var minutes := floori(float(tenths) / 600.0)
	var remainder := tenths % 600
	return "%02d:%02d.%d" % [
		minutes, floori(float(remainder) / 10.0), remainder % 10]


func _on_practice_mode_toggled(enabled: bool) -> void:
	_refresh_practice_controls()
	practice_mode_changed.emit(enabled)


func _on_practice_range_changed(low: float, high: float) -> void:
	_refresh_practice_range_labels()
	practice_range_changed.emit(low, high)


func _refresh_practice_range_labels() -> void:
	if not _practice_chart_ready:
		_practice_range_detail.text = "—"
		return
	var selected := practice_range()
	_practice_range_detail.text = "%s – %s" % [
		format_range_time(selected.x), format_range_time(selected.y)]


func _refresh_practice_controls() -> void:
	var enabled := _practice_chart_ready and _practice_mode_check.button_pressed
	_practice_range_slider.editable = enabled
	_preview_button.disabled = not enabled
	if not _practice_mode_check.button_pressed:
		_practice_range_hint.text = "勾选练习模式并选择有效谱面后可用"
	elif not _practice_chart_ready:
		_practice_range_hint.text = "选择有效谱面后可用"
	else:
		_practice_range_hint.text = "拖动两端滑块选择范围"
	_practice_range_title.modulate.a = 1.0 if enabled else 0.62
	_practice_range_detail.modulate.a = 1.0 if enabled else 0.62
