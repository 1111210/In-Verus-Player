class_name GameUI
extends CanvasLayer

## 开始 / 设置 / 暂停 / 结算界面的门面。开始与设置由独立面板组件负责，
## 本类保留界面切换、暂停恢复倒计时、文件选择与对 GameMain 的信号契约。

const SETTINGS := preload("res://Scripts/settings_store.gd")
const START_PANEL_SCRIPT := preload("res://Scripts/start_panel.gd")
const SETTINGS_PANEL_SCRIPT := preload("res://Scripts/settings_panel.gd")
const UI_BUILDER := preload("res://Scripts/ui_builder.gd")

signal chart_selected(path: String)
signal start_pressed(chart_delay_ms: float, speed: float, practice_rate: float,
		mouse_sensitivity: float)
signal settings_changed(settings: Dictionary)
signal practice_mode_changed(enabled: bool)
signal practice_range_changed(start_sec: float, end_sec: float)
signal preview_requested(start_sec: float, end_sec: float)
signal retry_pressed()
signal menu_pressed()
signal test_exit_requested()
signal pause_requested()
signal resume_requested()
signal resume_countdown_finished()

const PANEL_WIDTH := UI_BUILDER.PANEL_WIDTH
# 倍速练习：0.1x ~ 3.0x，允许两位小数
const PRACTICE_RATE_MIN := SETTINGS.PRACTICE_RATE_MIN
const PRACTICE_RATE_MAX := SETTINGS.PRACTICE_RATE_MAX
const PRACTICE_RATE_STEP := 0.01
# 练习范围以 0.1 秒为步长，范围两端与音频试听共用同一组时间
const PRACTICE_RANGE_STEP := 0.1
# 结算界面里判定数量的显示顺序
const COUNT_ORDER := ["Exact+", "Exact", "Near", "Break"]

var _root: Control
var _start_panel
var _settings_panel
var _pause_panel: PanelContainer
var _result_panel: PanelContainer
var _result_score: Label
var _result_rate: Label
var _result_meta: Label
# 每种判定各一行
var _result_rows: Dictionary = {}
var _file_dialog: FileDialog
var _pause_countdown_label: Label
var _pause_resume_button: Button
var _pause_retry_button: Button
var _pause_menu_button: Button
var _resume_countdown_remaining: float = 0.0
var _resume_countdown_active: bool = false
var _chart_test_mode: bool = false

# 以下只读属性保留旧控件访问入口，真实控件归对应面板所有。
var _autoplay_check: CheckBox:
	get:
		return _start_panel._autoplay_check
var _practice_rate_input: SpinBox:
	get:
		return _start_panel._practice_rate_input
var _practice_mode_check: CheckBox:
	get:
		return _start_panel._practice_mode_check
var _practice_range_slider:
	get:
		return _start_panel._practice_range_slider
var _practice_range_detail: Label:
	get:
		return _start_panel._practice_range_detail
var _preview_button: Button:
	get:
		return _start_panel._preview_button
var _start_button: Button:
	get:
		return _start_panel._start_button
var _settings_button: Button:
	get:
		return _start_panel._settings_button
var _hint_label: Label:
	get:
		return _start_panel._hint_label
var _chart_delay_input: SpinBox:
	get:
		return _settings_panel._chart_delay_input
var _speed_input: SpinBox:
	get:
		return _settings_panel._speed_input
var _mouse_sensitivity_input: LineEdit:
	get:
		return _settings_panel._mouse_sensitivity_input
var _settings_back_button: Button:
	get:
		return _settings_panel._settings_back_button
var _settings_hint_label: Label:
	get:
		return _settings_panel._settings_hint_label


func _ready() -> void:
	layer = 10
	_build_root()
	_build_start_panel()
	_build_settings_panel()
	_build_pause_panel()
	_build_result_panel()
	_build_file_dialog()
	show_menu()


func _process(delta: float) -> void:
	if not _resume_countdown_active:
		return
	_resume_countdown_remaining = maxf(0.0, _resume_countdown_remaining - delta)
	if _resume_countdown_remaining <= 0.0:
		_finish_resume_countdown()
		return
	_update_resume_countdown_label()


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if _settings_panel.visible:
		show_menu()
		get_viewport().set_input_as_handled()
	elif not _pause_panel.visible:
		pause_requested.emit()


# ------------------------------------------------------------------ 对外
func show_menu() -> void:
	_cancel_resume_countdown()
	_root.visible = true
	_start_panel.visible = true
	_settings_panel.visible = false
	_pause_panel.visible = false
	_result_panel.visible = false


## 打开独立设置界面。设置修改仍通过 settings_changed 交给 GameMain 保存。
func show_settings() -> void:
	_cancel_resume_countdown()
	set_hint("")
	_root.visible = true
	_start_panel.visible = false
	_settings_panel.visible = true
	_pause_panel.visible = false
	_result_panel.visible = false


func show_playing() -> void:
	_cancel_resume_countdown()
	_root.visible = false
	_start_panel.visible = false
	_settings_panel.visible = false
	_pause_panel.visible = false
	_result_panel.visible = false


func show_pause() -> void:
	_cancel_resume_countdown()
	_root.visible = true
	_start_panel.visible = false
	_settings_panel.visible = false
	_pause_panel.visible = true
	_result_panel.visible = false
	_pause_countdown_label.text = "游戏已暂停"


func start_resume_countdown(duration_sec: float) -> void:
	_resume_countdown_remaining = maxf(0.0, duration_sec)
	_resume_countdown_active = true
	_set_pause_buttons_disabled(true)
	_update_resume_countdown_label()
	if _resume_countdown_remaining <= 0.0:
		_finish_resume_countdown()


func is_resume_counting_down() -> bool:
	return _resume_countdown_active


## 切换测试谱面的暂停界面；测试模式只提供退出测试，不提供返回主菜单。
func set_chart_test_mode(enabled: bool) -> void:
	_chart_test_mode = bool(enabled)
	if _pause_menu_button != null:
		_pause_menu_button.text = "退出测试" if _chart_test_mode else "返回主菜单"
	if _pause_resume_button != null:
		_pause_resume_button.text = "继续" if _chart_test_mode else "返回"


func is_chart_test_mode() -> bool:
	return _chart_test_mode


func show_result(score: int, counts: Dictionary, total_accuracy: float,
		autoplay: bool = false, judge_points: int = 0,
		rate: float = 1.0, max_combo: int = 0) -> void:
	_cancel_resume_countdown()
	_root.visible = true
	_start_panel.visible = false
	_settings_panel.visible = false
	_pause_panel.visible = false
	_result_panel.visible = true
	# 自动播放时仅 Exact+ 显示实际数量，其余判定显示 autoplay。
	_result_score.text = "分数  %d" % score
	_result_rate.text = "倍率  %.2f×" % rate
	# 总精准度与倍速无关；连击取本局最大连击，分母是各档判定的总判定点数。
	_result_meta.text = "总精准度 %.2f%% ・ 连击：%d/%d" % [
		total_accuracy * 100.0, max_combo, judge_points]
	for verdict in COUNT_ORDER:
		var label: Label = _result_rows.get(verdict)
		if label == null:
			continue
		if autoplay and verdict != "Exact+":
			label.text = "%s：autoplay" % verdict
		else:
			label.text = "%s：%d" % [verdict, int(counts.get(verdict, 0))]


## 选好谱面后由 GameMain 回填状态
func set_chart_info(text: String, ok: bool) -> void:
	_start_panel.set_chart_info(text, ok)


func set_hint(text: String) -> void:
	_start_panel.set_hint(text)
	_settings_panel.set_hint(text)


func chart_delay_ms() -> float:
	return _settings_panel.chart_delay_ms()


func speed_multiplier() -> float:
	return _settings_panel.speed_multiplier()


func practice_rate() -> float:
	return _start_panel.practice_rate()


## 鼠标灵敏度：输入框内容必须是有限正浮点数，非法时返回 -1。
func mouse_sensitivity() -> float:
	return _settings_panel.mouse_sensitivity()


## 开始前校验鼠标灵敏度：非法时留在菜单并提示，不擅自改成默认值。
func _request_start() -> void:
	var sensitivity: float = mouse_sensitivity()
	if sensitivity <= 0.0:
		_start_panel.set_hint("鼠标灵敏度必须是正数。")
		return
	set_hint("")
	start_pressed.emit(chart_delay_ms(), speed_multiplier(), practice_rate(), sensitivity)


func autoplay_enabled() -> bool:
	return _start_panel.autoplay_enabled()


func set_autoplay(enabled: bool) -> void:
	_start_panel._autoplay_check.button_pressed = enabled


func practice_mode_enabled() -> bool:
	return _start_panel.practice_mode_enabled()


func practice_range_ready() -> bool:
	return _start_panel.practice_range_ready()


## 当前选中的练习时间范围 [开始秒, 结束秒]。
func practice_range() -> Vector2:
	return _start_panel.practice_range()


func practice_range_max() -> float:
	return _start_panel.practice_range_max()


## 为合法谱面配置可选时间轴。reset 为 true 时恢复整曲范围，
## 否则保留玩家拖动后的范围并夹进新时长。
func configure_practice_range(duration_sec: float, reset: bool = true) -> void:
	_start_panel.configure_practice_range(duration_sec, reset)


func clear_practice_range() -> void:
	_start_panel.clear_practice_range()


func set_preview_playing(active: bool) -> void:
	_start_panel.set_preview_playing(active)


func is_preview_playing() -> bool:
	return _start_panel.is_preview_playing()


static func format_range_time(seconds: float) -> String:
	return START_PANEL_SCRIPT.format_range_time(seconds)


func _on_preview_pressed() -> void:
	var selected := practice_range()
	preview_requested.emit(selected.x, selected.y)


## 把持久化设置回填到设置面板。
func apply_settings(settings: Dictionary) -> void:
	_settings_panel.apply_settings(settings)


## 当前会持久化的控件设置快照。鼠标灵敏度输入非法时该值为负数。
func settings_snapshot() -> Dictionary:
	return _settings_panel.settings_snapshot()


# ------------------------------------------------------------------ 搭建
func _build_root() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.08, 0.75)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)


func _build_start_panel() -> void:
	_start_panel = START_PANEL_SCRIPT.new()
	_root.add_child(_start_panel)
	_start_panel.choose_chart_requested.connect(_on_choose_chart_requested)
	_start_panel.settings_requested.connect(show_settings)
	_start_panel.start_requested.connect(_request_start)
	_start_panel.practice_mode_changed.connect(_on_start_practice_mode_changed)
	_start_panel.practice_range_changed.connect(_on_start_practice_range_changed)
	_start_panel.preview_pressed.connect(_on_preview_pressed)


func _build_settings_panel() -> void:
	_settings_panel = SETTINGS_PANEL_SCRIPT.new()
	_root.add_child(_settings_panel)
	_settings_panel.settings_changed.connect(_on_settings_panel_changed)
	_settings_panel.back_requested.connect(show_menu)


func _on_choose_chart_requested() -> void:
	_file_dialog.popup_centered()


func _on_start_practice_mode_changed(enabled: bool) -> void:
	practice_mode_changed.emit(enabled)


func _on_start_practice_range_changed(start_sec: float, end_sec: float) -> void:
	practice_range_changed.emit(start_sec, end_sec)


func _on_settings_panel_changed(values: Dictionary) -> void:
	settings_changed.emit(values)


func _build_pause_panel() -> void:
	_pause_panel = PanelContainer.new()
	_root.add_child(_pause_panel)
	var box := UI_BUILDER.make_panel(_pause_panel, "PausePanel", "已暂停")
	_pause_countdown_label = UI_BUILDER.make_title("游戏已暂停", 18)
	box.add_child(_pause_countdown_label)

	_pause_resume_button = Button.new()
	_pause_resume_button.text = "继续" if _chart_test_mode else "返回"
	_pause_resume_button.pressed.connect(func(): resume_requested.emit())
	box.add_child(_pause_resume_button)

	_pause_retry_button = Button.new()
	_pause_retry_button.text = "重试"
	_pause_retry_button.pressed.connect(func(): retry_pressed.emit())
	box.add_child(_pause_retry_button)

	_pause_menu_button = Button.new()
	_pause_menu_button.text = "退出测试" if _chart_test_mode else "返回主菜单"
	_pause_menu_button.pressed.connect(_on_pause_menu_pressed)
	box.add_child(_pause_menu_button)


func _build_result_panel() -> void:
	_result_panel = PanelContainer.new()
	_root.add_child(_result_panel)
	var box := UI_BUILDER.make_panel(_result_panel, "ResultPanel", "结算")
	_result_score = UI_BUILDER.make_title("分数  0", 32)
	box.add_child(_result_score)
	_result_rate = UI_BUILDER.make_title("倍率  1.00×", 16)
	box.add_child(_result_rate)
	_result_meta = UI_BUILDER.make_title("总精准度 0.00% ・ 连击：0/0", 14)
	box.add_child(_result_meta)

	# 每种判定一行
	var counts_box := VBoxContainer.new()
	counts_box.add_theme_constant_override("separation", 4)
	for verdict in COUNT_ORDER:
		var label := Label.new()
		label.text = "%s：0" % verdict
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 20)
		counts_box.add_child(label)
		_result_rows[verdict] = label
	box.add_child(counts_box)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	var retry := Button.new()
	retry.text = "重来一次"
	retry.pressed.connect(func(): retry_pressed.emit())
	var back := Button.new()
	back.text = "返回主菜单"
	back.pressed.connect(func(): menu_pressed.emit())
	buttons.add_child(retry)
	buttons.add_child(back)
	box.add_child(buttons)


func _update_resume_countdown_label() -> void:
	_pause_countdown_label.text = "%.2f 秒后继续" % _resume_countdown_remaining


func _finish_resume_countdown() -> void:
	_resume_countdown_active = false
	_resume_countdown_remaining = 0.0
	_set_pause_buttons_disabled(false)
	resume_countdown_finished.emit()


func _on_pause_menu_pressed() -> void:
	if _chart_test_mode:
		test_exit_requested.emit()
	else:
		menu_pressed.emit()


func _cancel_resume_countdown() -> void:
	_resume_countdown_active = false
	_resume_countdown_remaining = 0.0
	if _pause_retry_button != null:
		_set_pause_buttons_disabled(false)


func _set_pause_buttons_disabled(disabled: bool) -> void:
	_pause_resume_button.disabled = disabled
	_pause_retry_button.disabled = disabled
	_pause_menu_button.disabled = disabled


func _build_file_dialog() -> void:
	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = PackedStringArray(["*.json ; 谱面 JSON"])
	_file_dialog.title = "选择谱面 JSON"
	_file_dialog.current_dir = OS.get_user_data_dir()
	# 使用系统文件选择器
	_file_dialog.use_native_dialog = true
	_file_dialog.file_selected.connect(_on_file_selected)
	add_child(_file_dialog)


func _on_file_selected(path: String) -> void:
	_file_dialog.current_dir = path.get_base_dir()
	chart_selected.emit(path)
