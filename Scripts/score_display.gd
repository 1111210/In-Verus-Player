extends CanvasLayer

## 游玩 HUD：分数 + 谱面元数据。
## 全部画在 CanvasLayer（2D 叠加层）上，不再参与 3D 相机的透视。

# 字号：分数 > 曲目行 > 难度 / 谱师行
const SCORE_FONT_SIZE := 64
const TITLE_FONT_SIZE := 40
const META_FONT_SIZE := 22
# 分数固定 9 位，前面补零
const SCORE_DIGITS := 9
# 每帧向目标分数逼近的比例；差值小于 SNAP_EPSILON 时直接吸附
const SMOOTH_FACTOR := 0.1
const SNAP_EPSILON := 10000.0
# 左下角留白
const MARGIN_LEFT := 64.0
const MARGIN_BOTTOM := 32.0

## 目标分数；GameMain 只写这个值
var scores: int = 0

var _root: Control
var _column: VBoxContainer
var _score_label: Label
var _title_label: Label
var _difficulty_label: Label
var _author_label: Label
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


## 谱面元数据：音乐家 - 歌曲名 / 难度名 难度等级 / by 谱师
func set_chart_info(metadata: Dictionary) -> void:
	var artist := str(metadata.get("artist", "")).strip_edges()
	var title := str(metadata.get("title", "")).strip_edges()
	var difficulty_name := str(metadata.get("difficulty_name", "")).strip_edges()
	var difficulty_level := str(metadata.get("difficulty_level", "")).strip_edges()
	var author := str(metadata.get("author", "")).strip_edges()
	_title_label.text = "%s - %s" % [
		artist if not artist.is_empty() else "未知音乐家",
		title if not title.is_empty() else "未知曲目",
	]
	_difficulty_label.text = " ".join(PackedStringArray([
		difficulty_name if not difficulty_name.is_empty() else "未知难度",
		difficulty_level,
	])).strip_edges()
	_author_label.text = "by %s" % (author if not author.is_empty() else "未知谱师")
	_pin_bottom_left()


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
	_title_label = _make_label(TITLE_FONT_SIZE)
	_difficulty_label = _make_label(META_FONT_SIZE)
	_author_label = _make_label(META_FONT_SIZE)
	_column.add_child(_score_label)
	_column.add_child(_title_label)
	_column.add_child(_difficulty_label)
	_column.add_child(_author_label)
	_pin_bottom_left()


func _make_label(font_size: int) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.6))
	label.add_theme_constant_override("outline_size", 6)
	return label


## 内容增高时向上生长，保证左下角始终贴住屏幕
func _pin_bottom_left() -> void:
	_column.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE)
	_column.offset_left += MARGIN_LEFT
	_column.offset_right += MARGIN_LEFT
	_column.offset_top -= MARGIN_BOTTOM
	_column.offset_bottom -= MARGIN_BOTTOM
	_column.grow_vertical = Control.GROW_DIRECTION_BEGIN


func _format_score(value: int) -> String:
	var digits := str(maxi(value, 0))
	return "0".repeat(maxi(0, SCORE_DIGITS - digits.length())) + digits
