# slide_note.gd
class_name SlideNote
extends Node3D

## 滑键：判定与单键同一套时间分档（窗口 ×2、没有"滑太早"惩罚、任意幅度有效、
## 一次滑动可命中多个同向滑键、吸附到最优档位）。规则见 Scripts/slide_judge.gd。
## **反向滑动不成立**：滑动方向必须与谱面 direction 一致。

@onready var mesh_instance: MeshInstance3D = $MeshInstance3D

# --- 核心属性 ---
var target_time: float = 0.0
var direction: int = 1            # 仅用于楔形朝向的视觉翻转
var speed_group: SpeedGroup = null

var judge: SlideJudge = null

# 滑键的横向区域（世界 x）：中心 ± 宽度/2
var region_left: float = 0.0
var region_right: float = 0.0


func _ready():
	# 给它一个独特的颜色
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.5, 0.5, 1.0, 0.7)
	mat.transparency = StandardMaterial3D.TRANSPARENCY_ALPHA
	mesh_instance.material_override = mat
	# 区域由摆放时的 x 与 scale.x（= 宽度 × 方向）决定
	var half_width: float = absf(scale.x) * 0.5
	region_left = position.x - half_width
	region_right = position.x + half_width
	judge = SlideJudge.new()
	judge.setup(target_time)


## 由 GameMain 派发：本次滑动的横向区间 [from_x, to_x] 与本滑键区域相交
func on_swipe(from_x: float, to_x: float, now: float) -> void:
	if judge == null or judge.finalized:
		return
	# 反向滑动不判定（也不消耗滑键）
	if not SlideJudge.direction_matches(to_x - from_x, direction):
		return
	var low: float = minf(from_x, to_x)
	var high: float = maxf(from_x, to_x)
	if high < region_left or low > region_right:
		return
	var verdict := judge.register_swipe(now)
	if verdict != "":
		_finish(verdict)


func _process(_delta):
	var game = get_parent()
	var current_time: float = game.song_position_sec

	# 位置：与单键、空域同一套速度组映射（判定时刻一定落在判定线上）
	position.z = game.z_for_time(target_time, speed_group)

	# 自动播放：到达判定线即判 Exact+
	if game.is_autoplay():
		if current_time >= target_time:
			_finish("Exact+")
			return
		visible = game.in_view(position.z, position.z, game.SKY_PLANE_Y)
		return

	# 吸附判定的等待结束 / 一直没滑到时限 -> 结算
	var verdict := judge.poll(current_time)
	if verdict != "":
		_finish(verdict)
		return

	# 可见性：与单键同一套判据（判定平面后方的物件照样显示）
	visible = game.in_view(position.z, position.z, game.SKY_PLANE_Y)


func region_intersects(low: float, high: float) -> bool:
	return high >= region_left and low <= region_right


func is_judged() -> bool:
	return judge != null and judge.finalized


func _finish(verdict: String) -> void:
	# Break 0 分，其余按单键同一套分值；飘字走公共入口
	get_parent().add_score(verdict, global_position)
	queue_free()
