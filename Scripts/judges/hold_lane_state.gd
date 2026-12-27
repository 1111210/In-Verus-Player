class_name HoldLaneState
extends RefCounted

const TIME_UNITS = preload("res://Scripts/time_units.gd")

## 地面长按判定用的轨道状态查询。轨道下标为显示下标 0..8，覆盖 6 条常驻轨道和
## 中间 3 条临时轨道；一条轨道是否按住，取决于该轨按键时间线和临时轨道存在度。
##
## 一条轨道“按住”表示键盘实际按下且该时刻轨道存在：临时轨道要求存在度大于
## TrackGeometry.TEMP_LANE_EPSILON。覆盖范围内任意一条轨道按住即算长按保持，
## 多轨可以中途换轨而不断开。
##
## 判定器通过 held_intervals_between() 取得一段时间内所有保持区间。区间边界来自
## 按键时间线的跳变时刻与临时轨道存在度越过阈值的时刻，不逐帧采样，因此帧间短暂
## 松手也能被看见。区间均为左闭右开，按时间升序且已合并。

var _lanes: Array = []
var lane_start: int = 0
var lane_end: int = 0
## 临时轨道的存在度时间线；为 null 时临时轨道视为不存在。
var lane_changes: LaneChangeTimeline = null


## timelines：与显示轨道下标一一对应的 StateTimeline 数组（可以直接传 GameMain.track_keys）
func setup(timelines: Array, from_lane: int, to_lane: int,
		changes: LaneChangeTimeline = null) -> void:
	_lanes = timelines
	lane_start = mini(from_lane, to_lane)
	lane_end = maxi(from_lane, to_lane)
	lane_changes = changes


## 自成一轨的简单用法（自动播放等）：所有轨道共用同一条时间线
func setup_single(timeline: StateTimeline, from_lane: int, to_lane: int,
		changes: LaneChangeTimeline = null) -> void:
	var lanes: Array = []
	lanes.resize(TrackGeometry.DISPLAY_LANE_COUNT)
	lanes.fill(timeline)
	setup(lanes, from_lane, to_lane, changes)


func covers(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 该轨在 t 时刻是否存在：常驻轨道始终存在，临时轨道要求存在度大于 0。
func lane_exists(lane: int, t: float) -> bool:
	if not TrackGeometry.is_temp_index(lane):
		return true
	return lane_changes != null \
		and lane_changes.presence_at(t) > TrackGeometry.TEMP_LANE_EPSILON


## 指定时刻是否算“按住”：键盘实际按下，且该轨此刻存在。
func held_at(lane: int, t: float) -> bool:
	if lane < 0 or lane >= _lanes.size():
		return false
	var timeline: StateTimeline = _lanes[lane]
	if timeline == null or not timeline.state_at(t):
		return false
	return lane_exists(lane, t)


## 该轨在 t 时刻是否算“按住”，并且在该长按的覆盖范围内。
func held(lane: int, t: float) -> bool:
	return covers(lane) and held_at(lane, t)


## 覆盖范围内在 t 时刻是否有任意一条轨道按住。
func any_held(t: float) -> bool:
	for lane in range(lane_start, lane_end + 1):
		if held_at(lane, t):
			return true
	return false


## 返回 [t0, t1) 内覆盖范围内至少一条轨道按住的时间区间列表，元素为 [开始, 结束]。
## 不用 Vector2 保存绝对时刻：它的分量是 32 位浮点，毫秒到秒级时间会被舍入成假缺口。
## 用事件时间戳把区间切成状态恒定的子段，再在子段中点查询；因此松手与重新按住之间的
## 短暂间隔只要能按时间戳区分，就会被保留为一个未按住缺口。
func held_intervals_between(t0: float, t1: float) -> Array:
	var out: Array = []
	if t1 <= t0 + TIME_UNITS.EPS_SEC:
		return out
	var cuts: Array = []
	for lane in range(lane_start, lane_end + 1):
		if lane < 0 or lane >= _lanes.size():
			continue
		var timeline: StateTimeline = _lanes[lane]
		if timeline != null:
			for stamp in timeline.transition_times_between(t0, t1):
				cuts.append(float(stamp))
		if TrackGeometry.is_temp_index(lane) and lane_changes != null:
			for stamp in lane_changes.existence_change_times_between(t0, t1):
				cuts.append(float(stamp))
	cuts.sort()

	var cursor := t0
	for stamp in cuts:
		var t := float(stamp)
		if t <= cursor + TIME_UNITS.EPS_SEC:
			continue
		if t >= t1 - TIME_UNITS.EPS_SEC:
			break
		if any_held((cursor + t) * 0.5):
			if not out.is_empty() and absf(float(out[out.size() - 1][1]) - cursor) <= TIME_UNITS.EPS_SEC:
				out[out.size() - 1][1] = t
			else:
				out.append([cursor, t])
		cursor = t
	if t1 > cursor + TIME_UNITS.EPS_SEC and any_held((cursor + t1) * 0.5):
		if not out.is_empty() and absf(float(out[out.size() - 1][1]) - cursor) <= TIME_UNITS.EPS_SEC:
			out[out.size() - 1][1] = t1
		else:
			out.append([cursor, t1])
	return out
