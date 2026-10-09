class_name GameUI
extends CanvasLayer

## 开始界面 / 结算界面。全部用代码搭建（场景里只挂一个 CanvasLayer 节点），
## 逻辑通过信号交给 GameMain，UI 自己不知道谱面怎么打。

signal chart_selected(path: String)
signal start_pressed(delay_ms: float, speed: float)
signal example_pressed(delay_ms: float, speed: float, index: int)
signal retry_pressed()
signal menu_pressed()

const PANEL_WIDTH := 560.0
# 编辑器里自带的两个示例谱面（路径由 GameMain 解析）
const EXAMPLE_LABELS := ["demo", "test"]
# 结算界面里判定数量的显示顺序（与 score_display / counts 的键一致）
const COUNT_ORDER := ["Exact+", "Exact", "Near", "Break"]

var _root: Control
var _start_panel: PanelContainer
var _result_panel: PanelContainer
var _delay_input: SpinBox
var _speed_input: SpinBox
var _autoplay_check: CheckBox
var _start_button: Button
var _hint_label: Label
var _result_score: Label
var _result_meta: Label
# 结算最下面一行：把分数怎么来的摊开（各档合计 / 一倍得分 / Exact+ 附加分），方便对账
var _result_footer: Label
# 每种判定各一行（"Exact+：12" 之类；自动播放时显示 autoplay）
var _result_rows: Dictionary = {}
var _file_dialog: FileDialog

var _chosen_path: String = ""
var _has_chart: bool = false


func _ready() -> void:
	layer = 10
	_build_root()
	_build_start_panel()
	_build_result_panel()
	_build_file_dialog()
	show_menu()


# ------------------------------------------------------------------ 对外
func show_menu() -> void:
	_root.visible = true
	_start_panel.visible = true
	_result_panel.visible = false


func show_playing() -> void:
	_root.visible = false
	_start_panel.visible = false
	_result_panel.visible = false


func show_result(score: int, counts: Dictionary, note_count: int, autoplay: bool = false,
		judge_points: int = 0, one_x: float = 0.0) -> void:
	_root.visible = true
	_start_panel.visible = false
	_result_panel.visible = true
	# 分数照常显示；自动播放时每种判定数量都显示 autoplay
	_result_score.text = "分数  %d" % score
	# 「物件」是谱面里的物件个数；「判定点」才是各档判定数量的合计，
	# 也是一倍得分的分母（长按 = 开头 + 每个判定区间，空域/禁区 = 每个判定区间）
	_result_meta.text = "物件 %d ・ 判定点 %d" % [note_count, judge_points]
	var counted_total := 0
	for verdict in COUNT_ORDER:
		var label: Label = _result_rows.get(verdict)
		if label == null:
			continue
		counted_total += int(counts.get(verdict, 0))
		if autoplay:
			label.text = "%s：autoplay" % verdict
		else:
			label.text = "%s：%d" % [verdict, int(counts.get(verdict, 0))]
	# 对账用的一行：各档合计、一倍得分、Exact+ 附加分
	var bonus := int(counts.get("Exact+", 0))
	if autoplay:
		_result_footer.text = "判定点 %d（全部 autoplay，按 Exact+ 计分）・1 倍分 %.2f ・附加分 +%d" % [
			judge_points, one_x, bonus]
	else:
		_result_footer.text = "合计 %d ・ 1 倍分 %.2f（1e8 ÷ %d）・ Exact+ 附加分 +%d" % [
			counted_total, one_x, judge_points, bonus]


## 选好谱面后由 GameMain 回填状态（不展示谱面内容，只决定能不能开始）
func set_chart_info(text: String, ok: bool) -> void:
	_has_chart = ok
	_start_button.disabled = not ok
	print("[谱面] ", text)


func set_hint(text: String) -> void:
	_hint_label.text = text


func delay_ms() -> float:
	return float(_delay_input.value)


func speed_multiplier() -> float:
	return float(_speed_input.value)


func autoplay_enabled() -> bool:
	return _autoplay_check.button_pressed


func set_autoplay(enabled: bool) -> void:
	_autoplay_check.button_pressed = enabled


## 结算界面上显示的文本（自测用）
func result_text() -> String:
	var parts := PackedStringArray()
	parts.append(_result_score.text)
	parts.append(_result_meta.text)
	for verdict in COUNT_ORDER:
		var label: Label = _result_rows.get(verdict)
		if label != null:
			parts.append(label.text)
	parts.append(_result_footer.text)
	return "\n".join(parts)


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
	box.add_child(_title("AnteFalsus", 40))
	box.add_child(_title("选择谱面后开始（JSON 与编辑器导出格式相同）", 14))

	var choose := Button.new()
	choose.text = "选择谱面…"
	choose.pressed.connect(func(): _file_dialog.popup_centered())
	_row(box, "谱面", choose)

	_delay_input = SpinBox.new()
	_delay_input.min_value = -5000
	_delay_input.max_value = 5000
	_delay_input.step = 10
	_delay_input.value = 0
	_delay_input.suffix = " ms"
	_row(box, "音频延迟", _delay_input)

	_speed_input = SpinBox.new()
	_speed_input.min_value = 0.1
	_speed_input.max_value = 8.0
	_speed_input.step = 0.05
	_speed_input.value = 1.0
	_speed_input.suffix = " ×"
	_row(box, "基本流速", _speed_input)

	_autoplay_check = CheckBox.new()
	_autoplay_check.text = "自动播放（忽略输入 / 全部 Exact+ / 不捕捉鼠标）"
	box.add_child(_autoplay_check)

	_start_button = Button.new()
	_start_button.text = "开始游戏（使用所选谱面）"
	_start_button.disabled = true
	_start_button.pressed.connect(func(): start_pressed.emit(delay_ms(), speed_multiplier()))
	box.add_child(_start_button)

	# 示例谱面：读本机 res://Charts/ 里的文件（Charts 不进仓库，缺文件时 GameMain 会给出提示）
	var examples := HBoxContainer.new()
	examples.add_theme_constant_override("separation", 12)
	for index in GameUI.EXAMPLE_LABELS.size():
		var button := Button.new()
		button.text = "示例：%s" % GameUI.EXAMPLE_LABELS[index]
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(func(): example_pressed.emit(delay_ms(), speed_multiplier(), index))
		examples.add_child(button)
	box.add_child(examples)

	_hint_label = Label.new()
	_hint_label.text = "进入游戏后会有约 3 秒的预备时间；Esc 可切换鼠标锁定。"
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.add_theme_font_size_override("font_size", 12)
	box.add_child(_hint_label)


func _build_result_panel() -> void:
	var box := _make_panel("ResultPanel")
	_result_panel = box.get_parent().get_parent() as PanelContainer
	box.add_child(_title("结算", 40))
	_result_score = _title("分数  0", 32)
	box.add_child(_result_score)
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

	_result_footer = Label.new()
	_result_footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result_footer.add_theme_font_size_override("font_size", 12)
	box.add_child(_result_footer)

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


func _build_file_dialog() -> void:
	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = PackedStringArray(["*.json ; 谱面 JSON"])
	_file_dialog.title = "选择谱面 JSON"
	_file_dialog.current_dir = OS.get_user_data_dir()
	# 用系统（Windows 资源管理器）的文件选择器，而不是游戏内自绘的对话框
	_file_dialog.use_native_dialog = true
	_file_dialog.file_selected.connect(_on_file_selected)
	add_child(_file_dialog)


func _on_file_selected(path: String) -> void:
	_chosen_path = path
	_file_dialog.current_dir = path.get_base_dir()
	chart_selected.emit(path)
