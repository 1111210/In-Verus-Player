class_name TrackGeometry
extends RefCounted

## 6K 轨道的固定几何与坐标换算。物件不需要再通过 GameMain 转发这些纯计算。

const LANE_COUNT := 6
const TRACKS_X = [-2.85, -1.6, -0.525, 0.525, 1.6, 2.85]
const TRACKS_Y = [0.4, 0.025, 0.025, 0.025, 0.025, 0.4]
const TRACKS_ROTATION = [-30, 0, 0, 0, 0, 30]
const TRACKS_SCALE = [1.5, 1, 1, 1, 1, 1.5]

const SKY_MIN_X := -3.5
const SKY_MAX_X := 3.5
const SKY_PLANE_Y := 0.675
const NOTE_PLANE_PAD := 0.03


static func lane_basis(lane: int) -> Basis:
	var rotation := Basis(Vector3(0.0, 0.0, 1.0),
		deg_to_rad(float(TRACKS_ROTATION[lane])))
	return rotation * Basis.from_scale(Vector3(TRACKS_SCALE[lane], 1.0, 1.0))


static func lane_transform(lane: int, z: float = 0.0) -> Transform3D:
	return Transform3D(lane_basis(lane), Vector3(TRACKS_X[lane], TRACKS_Y[lane], z))


static func lane_center_x(lane_start: int, lane_end: int) -> float:
	return (TRACKS_X[lane_start] + TRACKS_X[lane_end]) * 0.5


static func lane_x_scale(lane: int) -> float:
	return TRACKS_SCALE[lane] * cos(deg_to_rad(float(TRACKS_ROTATION[lane])))


## 多轨按键里第 lane 轨分片应覆盖的世界 x 区间。
static func lane_span_world(lane_start: int, lane_end: int, lane: int) -> Vector2:
	var center := float(TRACKS_X[lane])
	var half := 0.5 * lane_x_scale(lane)
	var left := center - half
	var right := center + half
	if lane > lane_start:
		left = (float(TRACKS_X[lane - 1]) + center) * 0.5
	if lane < lane_end:
		right = (center + float(TRACKS_X[lane + 1])) * 0.5
	return Vector2(left, right)


static func lane_local_span(lane: int, world_left: float, world_right: float) -> Vector2:
	var scale_x := lane_x_scale(lane)
	var center := float(TRACKS_X[lane])
	return Vector2((world_left - center) / scale_x, (world_right - center) / scale_x)


static func lane_piece_transform(template: MeshInstance3D, a: float, b: float) -> Transform3D:
	var mesh := template.mesh as BoxMesh
	var width: float = mesh.size.x if mesh != null else 1.0
	var offset_x := template.transform.origin.x
	var scale_x: float = (b - a) / maxf(0.0001, width)
	var shift: float = a - scale_x * (offset_x - width * 0.5)
	return Transform3D(Basis.from_scale(Vector3(scale_x, 1.0, 1.0)),
		Vector3(shift, 0.0, 0.0)) * template.transform


static func ground_plane_y(lane_start: int, lane_end: int) -> float:
	return maxf(TRACKS_Y[lane_start], TRACKS_Y[lane_end]) + NOTE_PLANE_PAD
