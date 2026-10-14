class_name HoldLaneState
extends RefCounted

## 长按判定用的轨道状态 —— 对应原版 `_VD` 里的 6 条轨道状态数组 `_zD[6]`：
##  * `_LfA`（物理按住位）→ held()；
##  * `_nfA`（最近一次按下 / 抬起的事件时刻）→ last_event()。
##
## 原版 `_pz` PATH_A 用它把"tick 的误差"折算成输入时刻：
##   * 该轨此刻仍按住  → 输入时刻就是"现在"，误差 = 音符时间 − 现在；
##   * 该轨已经松手    → 输入时刻取最近一次按下/抬起事件，
##                       误差 = 音符时间 − 最近事件时刻（松手不会立刻变成"无输入"）；
##   * 多轨长按取所有覆盖轨道里绝对值最小的那个候选（允许中途换轨）。
## 证据见 `_extract/out/docs/06_音游判定机制分析.md` §3.4、§5.7。

var _lanes: Array = []
var lane_start: int = 0
var lane_end: int = 0


## timelines：与轨道下标一一对应的 StateTimeline 数组（可以直接传 GameMain.track_keys）
func setup(timelines: Array, from_lane: int, to_lane: int) -> void:
	_lanes = timelines
	lane_start = mini(from_lane, to_lane)
	lane_end = maxi(from_lane, to_lane)


## 自成一轨的简单用法（自动播放等）：所有轨道共用同一条时间线
func setup_single(timeline: StateTimeline, from_lane: int, to_lane: int) -> void:
	var lanes: Array = []
	lanes.resize(6)
	lanes.fill(timeline)
	setup(lanes, from_lane, to_lane)


func covers(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 该轨此刻是否物理按住
func held(lane: int, now: float) -> bool:
	if not covers(lane):
		return false
	var timeline: StateTimeline = _lanes[lane]
	return timeline != null and timeline.state_at(now)


## 覆盖范围内是否有任意一条轨道按住（原版判定"提前松手"用）
func any_held(now: float) -> bool:
	for lane in range(lane_start, lane_end + 1):
		if held(lane, now):
			return true
	return false


## 该轨最近一次按下/抬起事件时刻；从来没有过输入时返回 -INF
func last_event(lane: int, now: float) -> float:
	if not covers(lane):
		return -INF
	var timeline: StateTimeline = _lanes[lane]
	return -INF if timeline == null else timeline.last_event_at_or_before(now)


## 原版 PATH_A 的候选误差（毫秒）：跨轨取最小；完全没有输入时返回 INF，
## 于是阶梯会给出 NONE —— 判定点保持 pending，等 dt < −100ms 时自然变成 Break。
func best_error_ms(dt_ms: float, now: float) -> float:
	var best := INF
	var best_key := INF
	for lane in range(lane_start, lane_end + 1):
		var timeline: StateTimeline = _lanes[lane] if lane < _lanes.size() else null
		if timeline == null:
			continue
		var candidate := dt_ms
		var key := absf(dt_ms)
		if not timeline.state_at(now):
			var last := timeline.last_event_at_or_before(now)
			if last == -INF:
				continue
			var delta_ms := (now - last) * 1000.0
			candidate = dt_ms + delta_ms
			# 原版比较的是 |dt| + 已离开时长，而不是 |candidate|
			key = absf(dt_ms) + delta_ms
		if key < best_key:
			best_key = key
			best = candidate
	return best
