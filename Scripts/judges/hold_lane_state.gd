class_name HoldLaneState
extends RefCounted

## 长按判定用的轨道状态 —— 对应原版 `_VD` 里的轨道状态数组 `_zD[6]`：
##  * `_LfA`（物理按住位）→ held()；
##  * `_nfA`（最近一次按下 / 抬起的事件时刻）→ last_event()。
##
## 播放器把中间三条临时轨道也视为轨道，因此轨道下标扩展到显示下标 0..8，
## 判定逻辑与原版一致。
##
## 临时轨道的"按住"取键盘实际按下与存在度大于 0 的且：轨道不存在时压着键
## 也不算保持；重新出现时按键仍然按着，保持随之恢复。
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
## 临时轨道的存在度时间线；为 null 时临时轨道视为不存在。
var lane_changes: LaneChangeTimeline = null

# 显示轨道数量：6 条常驻轨道 + 3 条临时轨道
const DISPLAY_LANE_COUNT := 9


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
	lanes.resize(DISPLAY_LANE_COUNT)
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


## 指定时刻是否算"按住"：键盘实际按下，且该轨此刻存在。
func held_at(lane: int, t: float) -> bool:
	if lane < 0 or lane >= _lanes.size():
		return false
	var timeline: StateTimeline = _lanes[lane]
	if timeline == null or not timeline.state_at(t):
		return false
	return lane_exists(lane, t)


## 该轨此刻是否算"按住"
func held(lane: int, now: float) -> bool:
	return covers(lane) and held_at(lane, now)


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
##
## 判定点已经过去（dt_ms < 0）时，如果该轨在判定点时刻本来就按住，
## 输入误差按 0 计算：长按是连续输入，不能因为这一帧来晚了就丢掉 Exact+。
## 倍速练习下帧步进变大，这一条尤其重要。
##
## "按住"统一取 held_at()：临时轨道不存在的那段时间按松手处理。
## 判定点还没到时也要求该轨在判定点时刻仍然存在 —— 临时轨道不能靠
## 消失前的按住把判定点"提前吸附"成 Exact+。
func best_error_ms(dt_ms: float, now: float) -> float:
	var best := INF
	var best_key := INF
	var tick_time := now + dt_ms / 1000.0
	for lane in range(lane_start, lane_end + 1):
		var timeline: StateTimeline = _lanes[lane] if lane < _lanes.size() else null
		if timeline == null:
			continue
		var candidate := dt_ms
		var key := absf(dt_ms)
		if dt_ms < 0.0 and held_at(lane, tick_time):
			candidate = 0.0
			key = 0.0
		elif dt_ms >= 0.0 and held_at(lane, now) and lane_exists(lane, tick_time):
			# 按住状态会持续到判定点：误差就是 dt
			pass
		elif dt_ms < 0.0 and held_at(lane, now):
			# 判定点过去时该轨没有按住，但现在已经按住：用按下时刻算迟到误差
			var last := timeline.last_event_at_or_before(now)
			if last != -INF:
				candidate = (tick_time - last) * 1000.0
				key = absf(candidate)
		else:
			# 已经松手或轨道不存在：输入时刻取最近一次按下/抬起事件
			var last := timeline.last_event_at_or_before(now)
			if last == -INF:
				continue
			var delta_ms := (now - last) * 1000.0
			candidate = dt_ms + delta_ms
			# 原版使用 |dt| + 已离开时长作为候选键
			key = absf(dt_ms) + delta_ms
		if key < best_key:
			best_key = key
			best = candidate
	return best
