class_name GameUI
extends CanvasLayer

## 开始界面 / 结算界面。全部用代码搭建，
## 逻辑通过信号交给 GameMain，UI 自己不知道谱面怎么打。

signal chart_selected(path: String)
signal start_pressed(chart_delay_ms: float, speed: float, practice_rate: float,
		mouse_sensitivity: float)
signal retry_pressed()
signal menu_pressed()
signal pause_requested()
signal resume_requested()
signal resume_countdown_finished()

const PANEL_WIDTH := 560.0
# 倍速练习：0.1x ~ 3.0x，允许两位小数
const PRACTICE_RATE_MIN := 0.1
const PRACTICE_RATE_MAX := 3.0
const PRACTICE_RATE_STEP := 0.01
# 结算界面里判定数量的显示顺序
const COUNT_ORDER := ["Exact+", "Exact", "Near", "Break"]

var _root: Control
var _start_panel: PanelContainer
var _pause_panel: PanelContainer
var _result_panel: PanelContainer
var _chart_delay_input: SpinBox
var _speed_input: SpinBox
var _practice_rate_input: SpinBox
var _mouse_sensitivity_input: LineEdit
var _autoplay_check: CheckBox
var _start_button: Button
var _hint_label: Label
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

func _ready() -> void:
	layer = 10
	_build_root()
	_build_start_panel()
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
	if event.is_action_pressed("ui_cancel") and not _pause_panel.visible:
		pause_requested.emit()


# ------------------------------------------------------------------ 对外
func show_menu() -> void:
	_cancel_resume_countdown()
	_root.visible = true
	_start_panel.visible = true
	_pause_panel.visible = false
	_result_panel.visible = false


func show_playing() -> void:
	_cancel_resume_countdown()
	_root.visible = false
	_start_panel.visible = false
	_pause_panel.visible = false
	_result_panel.visible = false


func show_pause() -> void:
	_cancel_resume_countdown()
	_root.visible = true
	_start_panel.visible = false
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


func show_result(score: int, counts: Dictionary, note_count: int,
		autoplay: bool = false, judge_points: int = 0,
		rate: float = 1.0) -> void:
	_cancel_resume_countdown()
	_root.visible = true
	_start_panel.visible = false
	_pause_panel.visible = false
	_result_panel.visible = true
	# 自动播放时仅 Exact+ 显示实际数量，其余判定显示 autoplay。
	_result_score.text = "分数  %d" % score
	_result_rate.text = "倍率  %.2f×" % rate
	# 「物件」是谱面里的物件个数；「判定点」是各档判定的总数。
	_result_meta.text = "物件 %d ・ 判定点 %d" % [note_count, judge_points]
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
	_start_button.disabled = not ok
	print("[谱面] ", text)


func set_hint(text: String) -> void:
	_hint_label.text = text


func chart_delay_ms() -> float:
	return float(_chart_delay_input.value)


func speed_multiplier() -> float:
	return float(_speed_input.value)


func practice_rate() -> float:
	return float(_practice_rate_input.value)


## 鼠标灵敏度：输入框内容必须是有限正浮点数，非法时返回 -1。
## 不做范围限制，任何大于 0 的值都按原样使用。
func mouse_sensitivity() -> float:
	var text: String = _mouse_sensitivity_input.text.strip_edges()
	if not text.is_valid_float():
		return -1.0
	var value: float = text.to_float()
	if not is_finite(value) or value <= 0.0:
		return -1.0
	return value


## 开始前校验鼠标灵敏度：非法时留在菜单并提示，不擅自改成默认值。
func _request_start() -> void:
	var sensitivity: float = mouse_sensitivity()
	if sensitivity <= 0.0:
		set_hint("鼠标灵敏度必须是正数。")
		return
	set_hint("")
	start_pressed.emit(chart_delay_ms(), speed_multiplier(), practice_rate(), sensitivity)


func autoplay_enabled() -> bool:
	return _autoplay_check.button_pressed


func set_autoplay(enabled: bool) -> void:
	_autoplay_check.button_pressed = enabled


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


func _make_panel(panel_name: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.name = panel_name
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_root.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)
	return box


func _title(text: String, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size)
	return label


func _row(box: VBoxContainer, text: String, control: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(180, 0)
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	box.add_child(row)


func _build_start_panel() -> void:
	var box := _make_panel("StartPanel")
	_start_panel = box.get_parent().get_parent() as PanelContainer
	box.add_child(_title("In Verus Player", 40))
	box.add_child(_title("选择谱面后开始", 14))

	var choose := Button.new()
	choose.text = "选择谱面…"
	choose.pressed.connect(func(): _file_dialog.popup_centered())
	_row(box, "谱面", choose)

	_chart_delay_input = SpinBox.new()
	_chart_delay_input.min_value = -5000
	_chart_delay_input.max_value = 5000
	_chart_delay_input.step = 10
	_chart_delay_input.value = 0
	_chart_delay_input.suffix = " ms"
	_row(box, "音频延迟", _chart_delay_input)

	_speed_input = SpinBox.new()
	_speed_input.min_value = 0.1
	_speed_input.max_value = 8.0
	_speed_input.step = 0.05
	_speed_input.value = 1.0
	_speed_input.suffix = " ×"
	_row(box, "基本流速", _speed_input)

	_practice_rate_input = SpinBox.new()
	_practice_rate_input.min_value = PRACTICE_RATE_MIN
	_practice_rate_input.max_value = PRACTICE_RATE_MAX
	_practice_rate_input.step = PRACTICE_RATE_STEP
	_practice_rate_input.value = 1.0
	_practice_rate_input.suffix = " ×"
	_row(box, "倍速练习", _practice_rate_input)

	# 任意正浮点数：用文本框输入，避免被步长与上下限改写
	_mouse_sensitivity_input = LineEdit.new()
	_mouse_sensitivity_input.text = "1"
	_mouse_sensitivity_input.placeholder_text = "1"
	_mouse_sensitivity_input.tooltip_text = "任意正浮点数，1 为默认手感"
	_row(box, "鼠标灵敏度", _mouse_sensitivity_input)

	_autoplay_check = CheckBox.new()
	_autoplay_check.text = "自动播放"
	box.add_child(_autoplay_check)

	_start_button = Button.new()
	_start_button.text = "开始游戏"
	_start_button.disabled = true
	_start_button.pressed.connect(_request_start)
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


func _build_pause_panel() -> void:
	var box := _make_panel("PausePanel")
	_pause_panel = box.get_parent().get_parent() as PanelContainer
	box.add_child(_title("已暂停", 40))
	_pause_countdown_label = _title("游戏已暂停", 18)
	box.add_child(_pause_countdown_label)

	_pause_resume_button = Button.new()
	_pause_resume_button.text = "返回"
	_pause_resume_button.pressed.connect(func(): resume_requested.emit())
	box.add_child(_pause_resume_button)

	_pause_retry_button = Button.new()
	_pause_retry_button.text = "重试"
	_pause_retry_button.pressed.connect(func(): retry_pressed.emit())
	box.add_child(_pause_retry_button)

	_pause_menu_button = Button.new()
	_pause_menu_button.text = "返回主菜单"
	_pause_menu_button.pressed.connect(func(): menu_pressed.emit())
	box.add_child(_pause_menu_button)


func _build_result_panel() -> void:
	var box := _make_panel("ResultPanel")
	_result_panel = box.get_parent().get_parent() as PanelContainer
	box.add_child(_title("结算", 40))
	_result_score = _title("分数  0", 32)
	box.add_child(_result_score)
	_result_rate = _title("倍率  1.00×", 16)
	box.add_child(_result_rate)
	_result_meta = _title("物量 0", 14)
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
