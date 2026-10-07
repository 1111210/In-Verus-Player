# note.gd
class_name Note
extends Node3D

## 地面单键 / 多轨按键。
##
## 单轨：与原来一致 —— 场景里一个 BoxMesh，轨道变换写在节点上。
## 多轨：把每条轨道的方块**烘焙进一份网格**（侧轨的 ±30° 倾斜与 1.5 倍宽也随之烘焙），
##       并在整条按键的**最外侧两条边**各加一条高亮边界条：
##         左边界（最左轨的外边缘） / 中间（各轨主体） / 右边界（最右轨的外边缘）
##       内部轨道交界处不画边界，所以"一条多轨按键"与"并排的几条单轨按键"
##       在画面上能一眼区分（前者只有两条外边界，后者每条都有自己的边界）。
##       侧轨只可能出现在两端，所以它只需要边界那一种画法。
## 判定：与单轨完全一致，只是**按下范围内任意一条轨道**都算命中（covers_lane）。

const EDGE_TINT := Color(0.82, 0.91, 1.0, 1.0)   # 多轨按键的左右边界（比主体亮）
const EDGE_WIDTH := 0.16                          # 边界条宽度（轨道局部单位）

# 这个Note应该被击中的时间（秒）
var target_time: float = 0.0
# 轨道范围（含两端）；track = lane_start，供旧代码/飘字位置使用
var lane_start: int = 1
var lane_end: int = 1
var track: int = 1
# 所属速度组（由 GameMain 按谱面指定；null = 默认组）
var speed_group: SpeedGroup = null
# 是否已经被判定（判定后应立刻视为消失：queue_free 要到帧末才生效，
# 同帧的另一个按键必须能去找下一个物件）
var judged: bool = false

@onready var mesh_instance: MeshInstance3D = $MeshInstance3D


func covers_lane(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 轨道摆放（由 GameMain 在 add_child 之后调用，需要读父节点的轨道表）
func setup_lane() -> void:
	var game = get_parent()
	if lane_start == lane_end:
		position.x = game.TRACKS_X[lane_start]
		position.y = game.TRACKS_Y[lane_start]
		scale.x = game.TRACKS_SCALE[lane_start]
		rotation_degrees.z = game.TRACKS_ROTATION[lane_start]
		return
	_build_multi_lane_mesh(game)


func _build_multi_lane_mesh(game) -> void:
	var base: Mesh = mesh_instance.mesh
	var body := SurfaceTool.new()
	body.begin(Mesh.PRIMITIVE_TRIANGLES)
	for lane in range(lane_start, lane_end + 1):
		body.append_from(base, 0, game.lane_transform(lane))

	var edge := SurfaceTool.new()
	edge.begin(Mesh.PRIMITIVE_TRIANGLES)
	var edge_box := BoxMesh.new()
	edge_box.size = Vector3(EDGE_WIDTH, 0.09, 0.24)
	for lane in [lane_start, lane_end]:
		var sign_x := -1.0 if lane == lane_start else 1.0
		# 贴着该轨外侧边缘（局部 ±0.5）放一条亮边
		var local_x := sign_x * (0.5 - EDGE_WIDTH * 0.5)
		edge.append_from(edge_box, 0, game.lane_transform(lane) * Transform3D(Basis(), Vector3(local_x, 0.0, 0.0)))

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, body.commit_to_arrays())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, edge.commit_to_arrays())
	var body_material: Material = base.surface_get_material(0)
	if body_material != null:
		mesh.surface_set_material(0, body_material)
	var edge_material := StandardMaterial3D.new()
	edge_material.albedo_color = EDGE_TINT
	mesh.surface_set_material(1, edge_material)
	mesh_instance.mesh = mesh


func _process(_delta):
	var game = get_parent()
	var current_time: float = game.song_position_sec

	# 位置：判定时刻落在判定线上，其它时刻按 D(t) = ∫_t^{t_judge} v du 反推。
	# 与编辑器演示视图同一套算法 —— 变速时**已经在场上的物件**也会立刻重排，
	# 不再是"每个物件各自按固定速度积分"。
	position.z = game.z_for_time(target_time, speed_group)

	# 自动播放：到达判定线即判 Exact+（输入被忽略）
	if game.is_autoplay():
		if current_time >= target_time:
			game.add_score("Exact+", Vector3(global_position.x, global_position.y + 0.3, -0.5))
			judged = true
			queue_free()
			return
		visible = game.in_view(position.z, position.z)
		return

	# 判定窗口结束后按**时间**回收（原来用"飘过判定线多远"判断，
	# 那个标准会随流速变化而失准，也无法处理反向流速）。
	if current_time > target_time + game.JUDGE_WINDOW_BREAK:
		print("Break!")
		game.add_score("Break", Vector3(global_position.x, global_position.y, 0))
		judged = true
		queue_free()
		return

	# 可见性：落在可视范围内才显示 —— 判定平面**后方**（已经越过判定线、
	# 还在迟按窗口内）的物件照样显示；跑到镜头外或还在轨道尽头之外就不显示。
	visible = game.in_view(position.z, position.z)


func get_is_note() -> bool:
	return true
