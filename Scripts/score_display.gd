extends CanvasLayer

## 游玩 HUD：分数 + 连击数 + 实时准度 + 谱面元数据。
## 全部画在 CanvasLayer（2D 叠加层）上，独立于 3D 相机透视。

# 字号：分数 > 曲目行 > 难度 / 谱师行
const SCORE_FONT_SIZE := 64
const TITLE_FONT_SIZE := 40
const META_FONT_SIZE := 22
# 实时准度：分数下方的小字号百分比，只显示数字与百分号
const ACCURACY_FONT_SIZE := 20
const ACCURACY_OUTLINE_SIZE := 4
# 分数固定 9 位，前面补零
const SCORE_DIGITS := 9
# 每帧向目标分数逼近的比例；差值小于 SNAP_EPSILON 时直接吸附
const SMOOTH_FACTOR := 0.1
const SNAP_EPSILON := 10000.0
# 左上角留白
const MARGIN_LEFT := 64.0
const MARGIN_TOP := 32.0
# 连击数：屏幕顶部居中，只显示数字，位于轨道远端（物件出现处）上方
const COMBO_FONT_SIZE := 52
const COMBO_TOP_MARGIN := 10.0
# 元数据横向压缩：估算长度超过上限时把整行文字横向压扁，避免盖到轨道上。
# 长度估算：ASCII 字符记 1，其它字符记 2；压缩比例 = 上限 / 估算长度。
const TITLE_LENGTH_LIMIT := 25
const META_LENGTH_LIMIT := 30

## 目标分数；GameMain 只写这个值
var scores: int = 0
# 当前连击数；GameMain 在每次判定后写入
var combo: int = 0
# 实时准度 0..1；GameMain 在每次判定后写入
var accuracy: float = 0.0

var _root: Control
var _column: VBoxContainer
var _score_label: Label
var _title_label: Label
var _difficulty_label: Label
var _author_label: Label
var _combo_count: Label
var _accuracy_label: Label
var _displayed: float = 0.0


func _ready() -> void:
	layer = 5
	_build()
	reset()
	hide_hud()


func _process(_delta: float) -> void:
	var target := float(scores)
	_displayed = SMOOTH_FACTOR * target + (1.0 - SMOOTH_FACTOR) * _displayed
	if absf(_displayed - target) < SNAP_EPSILON:
		_displayed = target
	_score_label.text = _format_score(int(round(_displayed)))


## 新的一局：目标与显示值一起归零
func reset() -> void:
	scores = 0
	_displayed = 0.0
	_score_label.text = _format_score(0)
	set_combo(0)
	set_accuracy(0.0)


## 更新连击数显示
func set_combo(value: int) -> void:
	combo = maxi(value, 0)
	_combo_count.text = str(combo)


## 更新实时准度显示：输入为 0..1 的比例，按百分比保留两位小数。
func set_accuracy(value: float) -> void:
	accuracy = value
	_accuracy_label.text = "%.2f%%" % (accuracy * 100.0)


## 谱面元数据：音乐家 - 歌曲名 / 难度名 难度等级 / by 谱师
func set_chart_info(metadata: Dictionary) -> void:
	var artist := str(metadata.get("artist", "")).strip_edges()
	var title := str(metadata.get("title", "")).strip_edges()
	var difficulty_name := str(metadata.get("difficulty_name", "")).strip_edges()
	var difficulty_level := str(metadata.get("difficulty_level", "")).strip_edges()
	var author := str(metadata.get("author", "")).strip_edges()
	_fit_text(_title_label, "%s - %s" % [
		artist if not artist.is_empty() else "未知音乐家",
		title if not title.is_empty() else "未知曲目",
	], TITLE_LENGTH_LIMIT)
	_fit_text(_difficulty_label, " ".join(PackedStringArray([
		difficulty_name if not difficulty_name.is_empty() else "未知难度",
		difficulty_level,
	])).strip_edges(), META_LENGTH_LIMIT)
	_fit_text(_author_label, "by %s" % (author if not author.is_empty() else "未知谱师"),
		META_LENGTH_LIMIT)
	_pin_top_left()


## 给定文字并按估算长度决定横向压缩：超出上限时整体压扁到上限宽度。
## 文字左对齐，压缩后左端不动，只向右收窄。
func _fit_text(label: Label, text: String, limit: int) -> void:
	label.text = text
	var length := _text_length(text)
	var factor := 1.0 if length <= limit else float(limit) / float(length)
	var natural := label.get_minimum_size()
	label.size = natural
	label.scale = Vector2(factor, 1.0)
	var row := label.get_parent() as Control
	if row != null:
		row.custom_minimum_size = Vector2(natural.x * factor, natural.y)


## 估算文字宽度：ASCII 字符记 1，其它字符记 2。
static func _text_length(text: String) -> int:
	var total := 0
	for index in text.length():
		total += 1 if text.unicode_at(index) < 128 else 2
	return total


func show_hud() -> void:
	_root.visible = true


func hide_hud() -> void:
	_root.visible = false


# ------------------------------------------------------------------ 搭建
func _build() -> void:
	_root = Control.new()
	_root.name = "HudRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_column = VBoxContainer.new()
	_column.name = "Info"
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_theme_constant_override("separation", 2)
	_root.add_child(_column)

	_score_label = _make_label(SCORE_FONT_SIZE)
	_score_label.text = _format_score(0)
	_accuracy_label = _make_label(ACCURACY_FONT_SIZE, ACCURACY_OUTLINE_SIZE)
	_accuracy_label.text = "0.00%"
	_title_label = _make_label(TITLE_FONT_SIZE)
	_difficulty_label = _make_label(META_FONT_SIZE)
	_author_label = _make_label(META_FONT_SIZE)
	_column.add_child(_score_label)
	_column.add_child(_accuracy_label)
	_column.add_child(_make_label_row(_title_label))
	_column.add_child(_make_label_row(_difficulty_label))
	_column.add_child(_make_label_row(_author_label))
	_pin_top_left()

	_combo_count = _make_label(COMBO_FONT_SIZE)
	_combo_count.text = "0"
	_root.add_child(_combo_count)
	_pin_top_center()


func _make_label(font_size: int, outline_size: int = 6) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.6))
	label.add_theme_constant_override("outline_size", outline_size)
	return label


## 给标签套一层普通 Control：容器会重置直接子节点的缩放，
## 横向压缩施加在里层标签上，外层只负责提供压缩后的布局尺寸。
func _make_label_row(label: Label) -> Control:
	var row := Control.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(label)
	label.size = label.get_minimum_size()
	row.custom_minimum_size = label.size
	return row


## 内容增高时向下生长，保证左上角始终贴住屏幕
func _pin_top_left() -> void:
	_column.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE)
	_column.offset_left += MARGIN_LEFT
	_column.offset_right += MARGIN_LEFT
	_column.offset_top += MARGIN_TOP
	_column.offset_bottom += MARGIN_TOP
	_column.grow_vertical = Control.GROW_DIRECTION_END


## 连击数字贴住屏幕上边并水平居中，位数增加时向两侧对称展开
func _pin_top_center() -> void:
	_combo_count.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP,
		Control.PRESET_MODE_MINSIZE)
	_combo_count.offset_top += COMBO_TOP_MARGIN
	_combo_count.offset_bottom += COMBO_TOP_MARGIN
	_combo_count.grow_horizontal = Control.GROW_DIRECTION_BOTH


func _format_score(value: int) -> String:
	var digits := str(maxi(value, 0))
	return "0".repeat(maxi(0, SCORE_DIGITS - digits.length())) + digits
