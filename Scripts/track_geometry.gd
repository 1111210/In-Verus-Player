class_name TrackGeometry
extends RefCounted

## 地面轨道几何。常驻 6 条轨道：外侧两条是向外抬升的倾斜轨，中间四条平铺；
## 中间四条之间的缝隙里可以淡入三条临时轨道。显示上因此有 9 条轨道。
##
## 物件、输入与判定统一使用「显示轨道下标」0..8：
##   0 第 1 轨、1 第 2 轨、2 临时 1.5、3 第 3 轨、4 临时 2.5、
##   5 第 4 轨、6 临时 3.5、7 第 5 轨、8 第 6 轨。
## 谱面文件中的轨道编号（0..5 与 1.5 / 2.5 / 3.5）通过
## display_index_of() / lane_position_of() 与显示下标互转。
##
## 临时轨道出现前后：六条常驻轨道的横向宽度都是 1，其中外侧两条绕 z 轴转 30°
## 向外抬升，坡面长度取 1 / cos(30°)，投影到 x 轴后与中间四条同宽；
## 坡顶因此只比中间轨道高 0.577，不会越过天空平面（鼠标所在的那层）。
## 只有中间四条之间的缝隙（也就是临时轨道的宽度）从 0.1 线性变到 1；
## 外侧两条倾斜轨的内侧边缘始终贴着中间轨道的外侧边缘，跟着一起向外张开，
## 整块面板的全宽从 6.26 变到 8.96。外侧轨内侧压进去 OUTER_SEAM_OVERLAP，
## 接缝不会露出背景。
##
## 摄像机在 +z 一侧朝 -z 方向看，因此「摄像机后方」是更大的 z，「远处」是更小的 z。
## 临时轨道实体长 50，出现时中心从 +30（整块面板都在摄像机后方）线性滑到
## -20（轨道面板的位置）：远端先从画面下边缘探出，再一路延伸到轨道尽头；
## 透明度（1 = 完全透明）同时从 0.5 线性变为 0.2。消失时两者一起反向退回。
## 按键光效只跟随轨道宽度变化，z 位置与亮度始终与常驻轨道一致。

const LANE_COUNT := 6
const DISPLAY_LANE_COUNT := 9

# 显示轨道下标与谱面轨道编号的对应关系
const DISPLAY_LANE_POSITIONS = [0.0, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 5.0]
# 常驻轨道在显示下标里的位置
const PERMANENT_DISPLAY_INDEXES = [0, 1, 3, 5, 7, 8]
# 三条临时轨道的显示下标
const TEMP_DISPLAY_INDEXES = [2, 4, 6]

# 常驻轨道的固定几何：第 1 / 第 6 轨是向外倾斜的轨道，中间四条是平铺轨。
# 外侧轨道绕 z 轴转 30°，横向宽度与中间四条同为 1；坡面长度按 1 / cos(30°)
# 拉长，面板与按键都沿坡面放大，投影到 x 轴后正好是 1 宽。
const OUTER_TILT_DEG := 30.0
const OUTER_RAMP_LENGTH := 1.1547005383792515
# 坡面中点比内缘（与中间轨道相接处）高：坡长 × sin(30°) / 2。
const OUTER_BOARD_CENTER_Y := 0.2886751345948128
const TRACKS_Y = [OUTER_BOARD_CENTER_Y + 0.025, 0.025, 0.025, 0.025, 0.025,
	OUTER_BOARD_CENTER_Y + 0.025]
const TRACKS_ROTATION = [-OUTER_TILT_DEG, 0, 0, 0, 0, OUTER_TILT_DEG]
const TRACKS_SCALE = [OUTER_RAMP_LENGTH, 1, 1, 1, 1, OUTER_RAMP_LENGTH]

# 轨道面板中心高度。TRACKS_Y 是按键中心所在的几何面，面板比它低半个键高，
# 这样按键底边正好贴在面板上，不会互相穿插。
const TRACK_BOARD_Y = [OUTER_BOARD_CENTER_Y, 0.0, 0.0, 0.0, 0.0, OUTER_BOARD_CENTER_Y]

# 轨道面板所在的 z。常驻轨道面板与临时轨道的按键光效都停在这个位置。
const TRACK_BOARD_Z := -20.0
# 轨道面板沿 z 的长度：场景里轨道用的 PlaneMesh 都是 50
const TRACK_BOARD_LENGTH := 50.0
# 轨道最远端的 z。物件从这里开始下落，不会浮在轨道之外
const TRACK_FAR_Z := TRACK_BOARD_Z - TRACK_BOARD_LENGTH * 0.5
# 临时轨道实体的出现起点：面板网格长 50，中心在 +30 时整块面板都在摄像机
# 后方（远端在 +5，摄像机在 +2.71），出现后向 TRACK_BOARD_Z 滑去。
const TEMP_TRACK_START_Z := 30.0
# 临时轨道实体的透明度（0 = 不透明，1 = 完全透明）：完全不存在时 0.5，
# 完全出现时 0.2。按键光效不使用这两个值，亮度始终与常驻轨道一致。
const TEMP_TRACK_TRANSPARENCY_ABSENT := 0.5
const TEMP_TRACK_TRANSPARENCY_PRESENT := 0.2

# 中间四条常驻轨道的宽度固定为 1；它们之间的缝隙（也就是临时轨道）
# 在出现过程中从 0.1 线性变到 1。
const MIDDLE_WIDTH := 1.0
const GAP_WIDTH_ABSENT := 0.1
const GAP_WIDTH_PRESENT := 1.0
# 外侧倾斜轨的内侧边缘压进中间轨道这么多，接缝因此不会露出背景。
const OUTER_SEAM_OVERLAP := 0.02

# 临时轨道存在度低于该值时视为不存在。输入与物件显示共用这个阈值，
# 避免淡入淡出首尾帧出现"按键可用但轨道不可见"之类的偏差。
const TEMP_LANE_EPSILON := 1e-4

# 天空合法区的基础半宽（临时轨道完全不存在时）。合法区随轨道总宽度同比放大，
# 谱面的 0..1 始终映射到整块合法区，只有映射比例变化。
const SKY_MIN_X := -3.325
const SKY_MAX_X := 3.325
# 天空平面（鼠标与空域、禁区、滑键所在的那层）的高度。轨道坡顶只到 0.577，
# 天空物件不会与倾斜轨相交。
const SKY_PLANE_Y := 0.9
const NOTE_PLANE_PAD := 0.03


static func clamp_presence(value: float) -> float:
	return clampf(value, 0.0, 1.0)


static func display_index_of(lane_position: float) -> int:
	var best_index := 0
	var best_distance := INF
	for index in DISPLAY_LANE_POSITIONS.size():
		var distance := absf(float(DISPLAY_LANE_POSITIONS[index]) - lane_position)
		if distance < best_distance:
			best_distance = distance
			best_index = index
	return best_index


static func lane_position_of(display_index: int) -> float:
	return float(DISPLAY_LANE_POSITIONS[clampi(display_index, 0, DISPLAY_LANE_COUNT - 1)])


## 把任意轨道编号吸附到最近的合法轨道位置。
static func nearest_lane_position(lane_position: float) -> float:
	return lane_position_of(display_index_of(lane_position))


static func is_temp_index(display_index: int) -> bool:
	return TEMP_DISPLAY_INDEXES.has(display_index)


static func is_temp_lane(lane_position: float) -> bool:
	return is_temp_index(display_index_of(lane_position)) \
		and absf(nearest_lane_position(lane_position) - lane_position) <= 1e-6


## 轨道区间覆盖多少条物理轨道（含两端）。
static func display_span_count(lane_start: float, lane_end: float) -> int:
	return absi(display_index_of(lane_end) - display_index_of(lane_start)) + 1


## 常驻轨道在 _track_nodes / _track_lights 里的下标；临时轨道返回 -1。
static func permanent_index_of(display_index: int) -> int:
	return PERMANENT_DISPLAY_INDEXES.find(display_index)


## 中间四条常驻轨道之间的缝隙宽度，也是临时轨道的宽度。
static func middle_gap(presence: float) -> float:
	return lerpf(GAP_WIDTH_ABSENT, GAP_WIDTH_PRESENT, clamp_presence(presence))


## 中间四条常驻轨道的宽度：不随临时轨道出现而变化。
static func middle_width(_presence: float = 0.0) -> float:
	return MIDDLE_WIDTH


## 中间四条常驻轨道在当前存在度下的中心。四条轨道以原点对称，
## 中心间距 = 轨宽 + 缝隙。
static func middle_center(slot: int, presence: float) -> float:
	return (float(slot) - 1.5) * (MIDDLE_WIDTH + middle_gap(presence))


## 中间四条常驻轨道连同三条缝隙的总宽度。
static func middle_span(presence: float) -> float:
	return 4.0 * MIDDLE_WIDTH + 3.0 * middle_gap(presence)


## 外侧倾斜轨绕 z 轴旋转后的横向宽度：与中间四条常驻轨道相同。
static func outer_projected_width() -> float:
	return TRACKS_SCALE[0] * cos(deg_to_rad(float(TRACKS_ROTATION[0])))


## 外侧倾斜轨的中心 x（side = -1 左侧、+1 右侧）。
## 内侧边缘压在中间轨道外侧边缘上 OUTER_SEAM_OVERLAP，所以外侧轨会跟着
## 中间轨道一起向外张开。
static func outer_center(side: float, presence: float = 0.0) -> float:
	return side * (middle_span(presence) * 0.5 + outer_projected_width() * 0.5
		- OUTER_SEAM_OVERLAP)


## 整块轨道面板（含外侧倾斜轨）宽度的一半。
static func board_half_width(presence: float = 0.0) -> float:
	return middle_span(presence) * 0.5 + outer_projected_width() - OUTER_SEAM_OVERLAP


## 轨道面板表面在某个世界 x 处的高度：中间四条平铺轨是 0，
## 外侧两条倾斜轨从内缘开始向外线性升高。
static func board_surface_y(x: float, presence: float = 0.0) -> float:
	var inner := middle_span(presence) * 0.5 - OUTER_SEAM_OVERLAP
	var distance := absf(x) - inner
	if distance <= 0.0:
		return 0.0
	return distance * tan(deg_to_rad(absf(float(TRACKS_ROTATION[0]))))


## 轨道总宽度相对临时轨道完全不存在时的比例。
## 摄像头后撤与天空合法区都按这个比例缩放。
static func board_width_scale(presence: float = 0.0) -> float:
	return board_half_width(presence) / board_half_width(0.0)


## 天空合法区（鼠标可达范围）宽度的一半：与轨道总宽度同比放大，
## 谱面的 0..1 始终映射到整块合法区，只有映射比例变化。
static func sky_half_width(presence: float = 0.0) -> float:
	return SKY_MAX_X * board_width_scale(presence)


## 临时轨道面板与中间四条常驻轨道位于同一几何面。
static func temp_track_y() -> float:
	return float(TRACK_BOARD_Y[1])


## 临时轨道实体的 z：随存在度从 TEMP_TRACK_START_Z（摄像机后方）线性滑到
## TRACK_BOARD_Z（轨道面板位置）。
static func temp_track_z(presence: float) -> float:
	return lerpf(TEMP_TRACK_START_Z, TRACK_BOARD_Z, clamp_presence(presence))


## 临时轨道实体的透明度：出现过程中从 0.5 线性变化到 0.2，消失过程相反。
static func temp_track_transparency(presence: float) -> float:
	return lerpf(TEMP_TRACK_TRANSPARENCY_ABSENT,
		TEMP_TRACK_TRANSPARENCY_PRESENT, clamp_presence(presence))


## 显示轨道的世界 x 中心。
static func lane_center(display_index: int, presence: float = 0.0) -> float:
	if display_index <= 0:
		return outer_center(-1.0, presence)
	if display_index >= DISPLAY_LANE_COUNT - 1:
		return outer_center(1.0, presence)
	if display_index % 2 == 1:
		# 显示序号按两两一组折回常驻轨道：这里要的就是整数除法
		@warning_ignore("integer_division")
		return middle_center(int((display_index - 1) / 2), presence)
	# 临时轨道始终填满相邻两条中间轨道之间的缝隙，中心取两者中点。
	return (lane_center(display_index - 1, presence) \
		+ lane_center(display_index + 1, presence)) * 0.5


## 显示轨道的世界 x 宽度。外侧两条倾斜轨道的宽度是投影后的宽度。
static func lane_width(display_index: int, presence: float = 0.0) -> float:
	if display_index == 0 or display_index == DISPLAY_LANE_COUNT - 1:
		return outer_projected_width()
	if display_index % 2 == 1:
		return middle_width(presence)
	return middle_gap(presence)


static func lane_y(display_index: int) -> float:
	if display_index <= 0:
		return float(TRACKS_Y[0])
	if display_index >= DISPLAY_LANE_COUNT - 1:
		return float(TRACKS_Y[LANE_COUNT - 1])
	return float(TRACKS_Y[1])


static func lane_basis(display_index: int, presence: float = 0.0) -> Basis:
	if display_index <= 0 or display_index >= DISPLAY_LANE_COUNT - 1:
		var lane := 0 if display_index <= 0 else LANE_COUNT - 1
		var rotation := Basis(Vector3(0.0, 0.0, 1.0),
			deg_to_rad(float(TRACKS_ROTATION[lane])))
		return rotation * Basis.from_scale(Vector3(TRACKS_SCALE[lane], 1.0, 1.0))
	return Basis.from_scale(Vector3(lane_width(display_index, presence), 1.0, 1.0))


static func lane_transform(display_index: int, presence: float = 0.0,
		z: float = 0.0) -> Transform3D:
	return Transform3D(lane_basis(display_index, presence),
		Vector3(lane_center(display_index, presence), lane_y(display_index), z))


static func lane_world_span(display_index: int, presence: float = 0.0) -> Vector2:
	var center := lane_center(display_index, presence)
	var half := lane_width(display_index, presence) * 0.5
	return Vector2(center - half, center + half)


## 多轨按键中某一条轨道分片应覆盖的世界 x 区间。
## 外侧倾斜轨的内侧边缘已经压在中间轨道上，分片直接取轨道自己的宽度，
## 相邻分片因此严丝合缝，不会再露出一条缝。
static func piece_world_span(available: Array, position: int, presence: float) -> Vector2:
	return lane_world_span(int(available[position]), presence)


static func lane_local_span(display_index: int, presence: float,
		world_left: float, world_right: float) -> Vector2:
	var scale_x := lane_width(display_index, presence)
	var center := lane_center(display_index, presence)
	return Vector2((world_left - center) / scale_x, (world_right - center) / scale_x)


static func lane_piece_transform(template: MeshInstance3D, a: float, b: float) -> Transform3D:
	var mesh := template.mesh as BoxMesh
	var width: float = mesh.size.x if mesh != null else 1.0
	var offset_x := template.transform.origin.x
	var scale_x: float = (b - a) / maxf(0.0001, width)
	var shift: float = a - scale_x * (offset_x - width * 0.5)
	return Transform3D(Basis.from_scale(Vector3(scale_x, 1.0, 1.0)),
		Vector3(shift, 0.0, 0.0)) * template.transform


static func lane_center_x(first_index: int, last_index: int,
		presence: float = 0.0) -> float:
	return (lane_center(first_index, presence) + lane_center(last_index, presence)) * 0.5


## 按键绘制用的显示轨道下标。
## 常驻轨道始终绘制；临时轨道在存在度大于阈值时绘制，另外只要按键
## 本身跨过至少一条常驻轨道，临时轨道也一起绘制 —— 这样跨轨按键
## 不会因为临时轨道不存在而在缝隙处断开。
static func note_render_mask(first_index: int, last_index: int, presence: float) -> int:
	var low := mini(first_index, last_index)
	var high := maxi(first_index, last_index)
	var has_permanent := false
	for index in range(low, high + 1):
		if not is_temp_index(index):
			has_permanent = true
			break
	var mask := 0
	for index in range(low, high + 1):
		if is_temp_index(index) and not has_permanent \
				and clamp_presence(presence) <= TEMP_LANE_EPSILON:
			continue
		mask |= 1 << index
	return mask


static func indexes_from_mask(mask: int) -> Array:
	var out: Array = []
	for index in DISPLAY_LANE_COUNT:
		if mask & (1 << index):
			out.append(index)
	return out


## 物件飘字 / 近端裁剪使用的轨道几何面高度。
static func ground_plane_y(first_index: int, last_index: int) -> float:
	return maxf(lane_y(first_index), lane_y(last_index)) + NOTE_PLANE_PAD
