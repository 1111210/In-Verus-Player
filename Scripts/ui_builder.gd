extends RefCounted

## 界面面板的公共搭建工具。统一面板宽度、居中方式、字体层级和标签行布局。

const PANEL_WIDTH := 560.0


static func make_panel(owner: PanelContainer, panel_name: String,
		title_text: String, subtitle_text: String = "") -> VBoxContainer:
	owner.name = panel_name
	owner.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	owner.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	owner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	owner.grow_vertical = Control.GROW_DIRECTION_BOTH
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	owner.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)
	box.add_child(make_title(title_text, 40))
	if not subtitle_text.is_empty():
		box.add_child(make_title(subtitle_text, 14))
	return box


static func make_title(text: String, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size)
	return label


## 增加一行左侧说明、右侧控件的标签行。
static func add_row(box: VBoxContainer, text: String, control: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(180, 0)
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	box.add_child(row)
