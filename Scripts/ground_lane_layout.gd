class_name GroundLaneLayout
extends RefCounted

## 地面单键与长按共用的轨道布局计算。只维护覆盖范围、当前可用轨道和布局版本，
## 计算分片的位置、缩放与飘字中心；具体节点由物件脚本建立和释放。

var lane_first: int = 0
var lane_last: int = 0
var span_count: int = 0
var available_mask: int = 0
var available_lanes: Array = []
var single_style: bool = false
var _revision: int = -1


func setup(lane_start: float, lane_end: float) -> void:
	lane_first = mini(TrackGeometry.display_index_of(lane_start),
		TrackGeometry.display_index_of(lane_end))
	lane_last = maxi(TrackGeometry.display_index_of(lane_start),
		TrackGeometry.display_index_of(lane_end))
	span_count = lane_last - lane_first + 1
	available_mask = 0
	available_lanes = []
	single_style = false
	_revision = -1


## 当前布局版本是否已经处理。未变化时物件不必重新计算分片几何。
func is_current(revision: int) -> bool:
	return _revision == revision


## 同步存在度与布局版本。返回 true 表示绘制哪些分片发生变化，需要重建节点；
## 返回 false 且版本已更新时只需重算现有分片的变换。
func sync(presence: float, revision: int, force: bool = false) -> bool:
	var mask := TrackGeometry.note_render_mask(lane_first, lane_last, presence)
	var rebuild := force or mask != available_mask
	_revision = revision
	if not rebuild:
		return false
	available_mask = mask
	available_lanes = TrackGeometry.indexes_from_mask(mask)
	single_style = available_lanes.size() == 1
	return true


## 指定分片模板在某条显示轨道上的最终变换。模板保留自身在场景里的局部变换。
func transform_for(template: MeshInstance3D, lane: int, slot: int,
		presence: float) -> Transform3D:
	if single_style:
		return TrackGeometry.lane_transform(lane, presence) * template.transform
	var world := TrackGeometry.piece_world_span(available_lanes, slot, presence)
	var span := TrackGeometry.lane_local_span(lane, presence, world.x, world.y)
	return TrackGeometry.lane_transform(lane, presence) \
		* TrackGeometry.lane_piece_transform(template, span.x, span.y)


## 飘字位置横坐标：按当前实际绘制的分片范围取中心。
func popup_center_x(presence: float) -> float:
	if not available_lanes.is_empty():
		var last := available_lanes.size() - 1
		var first_span := TrackGeometry.piece_world_span(available_lanes, 0, presence)
		var last_span := TrackGeometry.piece_world_span(available_lanes, last, presence)
		return (first_span.x + last_span.y) * 0.5
	return TrackGeometry.lane_center_x(lane_first, lane_last, presence)
