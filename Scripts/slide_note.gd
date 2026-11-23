# slide_note.gd
class_name SlideNote
extends Node3D

## 滑键（原版 Flick）：判定窗口是单键的 2 倍（50 / 100 / 200 ms），
## 且在窗口内"吸附"到出现过的最优档位；过点后档位冻结并落地。
## 规则见 Scripts/judges/slide_judge.gd。
## **反向滑动不成立**：滑动方向必须与谱面 direction 一致。
##
## 外观：场景里备了两个楔形，只显示需要的那一个——
##  * 楔形「薄端 → 厚端」的方向就是滑动方向，所以不需要用负缩放去镜像
##
##  * 左滑= 半透明黄，右滑= 半透明绿。

## 左滑 / 右滑的配色
const COLOR_LEFT := Color(1.0, 0.86, 0.25, 0.55)
const COLOR_RIGHT := Color(0.35, 1.0, 0.45, 0.55)
## 渐变透明度：厚端保持配色本身的透明度，尾端淡出到比空域 / 禁区更透明
const TAIL_ALPHA := 0.12
const SLIDE_SHADER: Shader = preload("res://Scripts/slide_gradient.gdshader")

@onready var mesh_left: MeshInstance3D = $MeshLeft
@onready var mesh_right: MeshInstance3D = $MeshRight

# --- 核心属性 ---
var target_time: float = 0.0
var direction: int = 1            # -1 = 左滑，+1 = 右滑：决定显示哪个楔形，判定也用它筛方向
var speed_group: SpeedGroup = null

var judge: SlideJudge = null
# 隔帧计算的相位
var _view_phase: int = 0
# 已经应用过的天空缩放
var _applied_sky_scale: float = -1.0
# 滑键的横向区域：中心 ± 宽度/2
var region_left: float = 0.0
var region_right: float = 0.0


func _ready():
	var game = get_parent()
	_view_phase = game.view_phase()
	game.schedule_activation(self, target_time, target_time, TrackGeometry.SKY_PLANE_Y)
	# 按方向只显示一个楔形：左滑 = 半透明黄，右滑 = 半透明绿
	var is_left: bool = direction < 0
	var mesh: MeshInstance3D = mesh_left if is_left else mesh_right
	mesh_left.visible = is_left
	mesh_right.visible = not is_left
	var mat := ShaderMaterial.new()
	mat.shader = SLIDE_SHADER
	mat.set_shader_parameter("tint", COLOR_LEFT if is_left else COLOR_RIGHT)
	mat.set_shader_parameter("tail_alpha", TAIL_ALPHA)
	# 厚端指向滑动方向：左滑在 -x，右滑在 +x
	mat.set_shader_parameter("head_sign", -1.0 if is_left else 1.0)
	# 滑键是最上层物件
	mat.render_priority = DrawOrder.layer_priority(DrawOrder.LAYER_SLIDE)
	mesh.material_override = mat
	# 区域由摆放时的 x 与 scale.x决定（都是未缩放的谱面坐标）
	var half_width: float = absf(scale.x) * 0.5
	region_left = position.x - half_width
	region_right = position.x + half_width
	judge = SlideJudge.new()
	judge.setup(target_time)
	# 视觉位置与宽度按天空合法区放大；判定区间始终保持未缩放的谱面坐标
	_apply_sky_scale(game)


## 由 GameMain 派发：本次滑动的横向区间 [from_x, to_x] 与本滑键区域相交
func on_swipe(from_x: float, to_x: float, now: float) -> void:
	if judge == null or judge.finalized:
		return
	# 反向滑动不判定
	if not SlideJudge.direction_matches(to_x - from_x, direction):
		return
	var low: float = minf(from_x, to_x)
	var high: float = maxf(from_x, to_x)
	if high < region_left or low > region_right:
		return
	var verdict := judge.register_swipe(now)
	if verdict != "":
		_finish(verdict)


## 滑键区域本身按未缩放的谱面坐标计算；视觉位置与宽度按天空合法区缩放。
## 判定区间始终用未缩放坐标，光标也在同一套坐标里比较。
## 缩放只在轨道布局变化时改，避免每帧写节点变换。
func _apply_sky_scale(game) -> void:
	var sky: float = game.sky_scale()
	if absf(sky - _applied_sky_scale) <= 1e-9:
		return
	_applied_sky_scale = sky
	var center := (region_left + region_right) * 0.5
	position.x = center * sky
	scale.x = (region_right - region_left) * sky


func _process(_delta):
	var game = get_parent()
	if judge == null or judge.finalized:
		return
	_apply_sky_scale(game)
	var current_time: float = game.song_position_sec

	# 位置：与单键、空域同一套速度组映射；
	# 可见时每帧算，远在轨道之外时隔帧算
	if game.view_due(visible, _view_phase):
		position.z = game.z_for_time(target_time, speed_group)
		visible = game.in_view(position.z, position.z, TrackGeometry.SKY_PLANE_Y)

	# 自动播放：到达判定线即判 Exact+
	if game.is_autoplay():
		if current_time >= target_time:
			_finish(judge.mark_exact())
			return
		return

	# 过点后不能再升档 / 一直没滑到 -200ms -> 结算
	var verdict := judge.poll(current_time)
	if verdict != "":
		_finish(verdict)
		return


func region_intersects(low: float, high: float) -> bool:
	return high >= region_left and low <= region_right


## 本物件贡献的判定数量
func judgement_point_count() -> int:
	return 1


func is_judged() -> bool:
	return judge != null and judge.finalized


func _finish(verdict: String) -> void:
	# Break 0 分，其余按单键同一套分值；飘字走公共入口。
	# 判定器在给出判定时已经锁定，这里只负责结算与回收。
	var game = get_parent()
	# 飘字落在滑键区域在判定线上的中点：不能用物件当前的 global_position ——
	# 提前判定时它还没滑到判定线，拖到窗口末尾才判定时又可能已经出了画面。
	# 区域是未缩放的谱面坐标，落回世界时乘上天空缩放。
	var popup := Vector3((region_left + region_right) * 0.5 * game.sky_scale(),
		TrackGeometry.SKY_PLANE_Y, 0.0)
	game.apply_judgement(verdict, popup)
	game.mark_for_destroy(self)
