extends PanelContainer

## 独立设置面板：构建音频延迟、基本流速、鼠标灵敏度控件并立即发出规范化前的快照。
## 只负责表单状态，不读写游戏时钟；持久化由 GameMain 与 SettingsStore 处理。

signal settings_changed(settings: Dictionary)
signal back_requested()

const SETTINGS = preload("res://Scripts/settings_store.gd")
const UI_BUILDER = preload("res://Scripts/ui_builder.gd")

var _chart_delay_input: SpinBox
var _speed_input: SpinBox
var _mouse_sensitivity_input: LineEdit
var _settings_back_button: Button
var _settings_hint_label: Label
var _applying_settings: bool = false
var _last_valid_sensitivity: float = SETTINGS.DEFAULT_MOUSE_SENSITIVITY


func _ready() -> void:
	var box := UI_BUILDER.make_panel(self, "SettingsPanel", "设置", "修改后自动保存")
	_chart_delay_input = SpinBox.new()
	_chart_delay_input.min_value = SETTINGS.CHART_DELAY_MIN_MS
	_chart_delay_input.max_value = SETTINGS.CHART_DELAY_MAX_MS
	_chart_delay_input.step = 10
	_chart_delay_input.value = SETTINGS.DEFAULT_CHART_DELAY_MS
	_chart_delay_input.suffix = " ms"
	UI_BUILDER.add_row(box, "音频延迟", _chart_delay_input)

	_speed_input = SpinBox.new()
	_speed_input.min_value = SETTINGS.SPEED_MIN
	_speed_input.max_value = SETTINGS.SPEED_MAX
	_speed_input.step = 0.05
	_speed_input.value = SETTINGS.DEFAULT_SPEED_MULTIPLIER
	_speed_input.suffix = " ×"
	UI_BUILDER.add_row(box, "基本流速", _speed_input)

	# 任意正浮点数：用文本框输入，避免被步长与上下限改写
	_mouse_sensitivity_input = LineEdit.new()
	_mouse_sensitivity_input.text = str(SETTINGS.DEFAULT_MOUSE_SENSITIVITY)
	_mouse_sensitivity_input.placeholder_text = "1"
	_mouse_sensitivity_input.tooltip_text = "任意正浮点数，1 为默认手感"
	UI_BUILDER.add_row(box, "鼠标灵敏度", _mouse_sensitivity_input)

	_settings_back_button = Button.new()
	_settings_back_button.text = "返回"
	_settings_back_button.pressed.connect(func(): back_requested.emit())
	box.add_child(_settings_back_button)

	_settings_hint_label = Label.new()
	_settings_hint_label.text = ""
	_settings_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_settings_hint_label.add_theme_font_size_override("font_size", 12)
	box.add_child(_settings_hint_label)

	_chart_delay_input.value_changed.connect(_on_setting_control_changed)
	_speed_input.value_changed.connect(_on_setting_control_changed)
	_mouse_sensitivity_input.text_changed.connect(_on_setting_control_changed)


func chart_delay_ms() -> float:
	return float(_chart_delay_input.value)


func speed_multiplier() -> float:
	return float(_speed_input.value)


## 输入框内容必须是有限正浮点数，非法时返回 -1。
func mouse_sensitivity() -> float:
	var text: String = _mouse_sensitivity_input.text.strip_edges()
	if not text.is_valid_float():
		return -1.0
	var value: float = text.to_float()
	if not is_finite(value) or value <= 0.0:
		return -1.0
	return value


func set_hint(text: String) -> void:
	_settings_hint_label.text = text


## 把持久化设置回填到控件；回填过程不触发 settings_changed。
func apply_settings(settings: Dictionary) -> void:
	var values: Dictionary = SETTINGS.normalize(settings)
	_applying_settings = true
	_chart_delay_input.set_value_no_signal(float(values["chart_delay_ms"]))
	_speed_input.set_value_no_signal(float(values["speed_multiplier"]))
	_mouse_sensitivity_input.text = str(float(values["mouse_sensitivity"]))
	_last_valid_sensitivity = float(values["mouse_sensitivity"])
	_applying_settings = false


## 当前会持久化的控件快照；灵敏度暂时非法时为负数。
func settings_snapshot() -> Dictionary:
	return {
		"chart_delay_ms": chart_delay_ms(),
		"speed_multiplier": speed_multiplier(),
		"mouse_sensitivity": mouse_sensitivity(),
	}


func _on_setting_control_changed(_value: Variant = null) -> void:
	if _applying_settings:
		return
	var sensitivity := mouse_sensitivity()
	if sensitivity > 0.0:
		_last_valid_sensitivity = sensitivity
	var values := settings_snapshot()
	values["mouse_sensitivity"] = _last_valid_sensitivity
	settings_changed.emit(values)
