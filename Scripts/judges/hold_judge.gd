class_name HoldJudge
extends RefCounted

const TIME_UNITS = preload("res://Scripts/time_units.gd")

## 地面长按判定器。
##
## 判定点由开头点击 1 个和若干 tick 组成，tick 的时间窗由 GameMain.hold_tick_windows()
## 按长按开头时刻的一拍时长 B 生成。中间 BPM 变化只改变长按实际时长，不改变 tick 划分、
## 松手计时或长松手阈值。
##
## 所有时间都是谱面时间（秒）。每个长按维护一个松手时间 r：覆盖范围内任一轨道有效按住
## 期间为 0，失去全部按住后从 0 递增。长按初始松手时间为 0，从未按住过时从开头时刻
## 起由 0 递增，经过 B 秒达到长松手阈值。
## 每个 tick 记录观测窗口内的最小值、最大值以及是否真正按住过（was_held）：
##   （1）全程按住，max 为 0，判 Exact+；
##   （2）既有按住又有未按住，max 大于 0 且 was_held，判 Near；
##   （3）全程未按住，max 是窗口结束时的 r。若 max 达到 B，判 Break；否则该 tick 挂起，
##       等待下一次有效按住（Near）、r 达到 B（Break）或长按结束（Near）。
## 没有 Exact 档。松手瞬间 r 也等于 0，所以“是否按住过”必须用 was_held 判断，不能看 min。
##
## 开头被实际按下并完成判定后（包括提前按下导致开头 Break），记录该按下时刻。
## 结束时刻不晚于这个时刻的 tick 保持原观测；尚未结束的 tick 从该时刻重新开始观测，
## 此前记录的 min、max、was_held 清零。自动 Break 不清零。后续按下只把 r 置 0。
##
## 观测窗口与开头重置都在事件时间戳上严格按左闭右开处理：结束时刻不晚于开头按下时刻的
## tick 不受重置影响。计时数值的分辨率来自谱面时钟，键盘事件本身的送达精度见输入层。

const NO_RESET := -INF

## 每个 tick 的观测窗口，绝对歌曲秒，与 tick_starts、tick_ends 等长。
var tick_starts: PackedFloat64Array = PackedFloat64Array()
var tick_ends: PackedFloat64Array = PackedFloat64Array()
## 与 tick 等长：空字符串表示尚未落定。
var verdicts: Array = []
var judged_count: int = 0

## 每个 tick 的观测记录。空记录哨兵：min = 0，max = -1，was_held = false。
var min_release: PackedFloat64Array = PackedFloat64Array()
var max_release: PackedFloat64Array = PackedFloat64Array()
var was_held: PackedByteArray = PackedByteArray()
var _window_closed: PackedByteArray = PackedByteArray()

var head_time: float = 0.0
var end_time: float = 0.0
## 开头时刻的一拍时长，秒。松手计时、tick 窗口与长松手阈值都只使用这个值。
var beat_sec: float = 0.0
var head_tier: int = JudgeTier.NONE
var head_verdict: String = ""
var head_judged: bool = false

## 完成开头判定的实际按下时刻；NO_RESET 表示还没有被实际按下完成判定。
var _reset_time: float = NO_RESET


## windows 为 GameMain.hold_tick_windows() 返回的 [开始秒, 结束秒] 列表。
func setup(windows: Array, start_sec: float, tail_sec: float, start_beat_sec: float) -> void:
	tick_starts = PackedFloat64Array()
	tick_ends = PackedFloat64Array()
	for item in windows:
		tick_starts.append(float(item[0]))
		tick_ends.append(float(item[1]))
	verdicts = []
	verdicts.resize(tick_ends.size())
	verdicts.fill("")
	judged_count = 0
	beat_sec = maxf(1e-9, start_beat_sec)
	head_time = start_sec
	end_time = maxf(tail_sec, start_sec)
	head_tier = JudgeTier.NONE
	head_verdict = ""
	head_judged = false
	_reset_time = NO_RESET
	var count := tick_ends.size()
	min_release = PackedFloat64Array()
	min_release.resize(count)
	min_release.fill(0.0)
	max_release = PackedFloat64Array()
	max_release.resize(count)
	max_release.fill(-1.0)
	was_held = PackedByteArray()
	was_held.resize(count)
	was_held.fill(0)
	_window_closed = PackedByteArray()
	_window_closed.resize(count)
	_window_closed.fill(0)


func judgement_point_count() -> int:
	return tick_ends.size() + 1


func is_finished() -> bool:
	return head_judged and judged_count >= tick_ends.size()


## 主程序派发一次开头点击。窗口判定与档位沿用单键的阶梯 A；
## 实际按下即记录重置时刻，提前按下被判 Break 也算完成开头判定。
func on_press(press_time: float) -> Array:
	var out: Array = []
	if head_judged:
		return out
	if not TapJudge.in_press_window(head_time - press_time):
		return out
	head_tier = JudgeTier.tap_press_tier((head_time - press_time) * 1000.0)
	head_verdict = JudgeTier.bucket(head_tier)
	head_judged = true
	_reset_time = press_time
	# 不在这里逐项清零：_observation_start() 把结束晚于按下时刻的 tick 的统计起点
	# 移到按下时刻，等价于清空这些 tick 在按下之前采集的读数；已结束的 tick 不受影响。
	out.append([-1, head_verdict])
	return out


## 推进到 now。返回本帧新产生的判定 [[下标, verdict], ...]，下标 -1 是开头点击。
func step(now: float, lanes: HoldLaneState) -> Array:
	var out: Array = []
	# 开头窗口走完仍没有实际按下：自动 Break，不触发 tick 记录清零。
	if not head_judged and (now - head_time) * 1000.0 > JudgeTier.A_NEAR + 1e-9:
		head_tier = JudgeTier.MISS
		head_verdict = JudgeTier.bucket(head_tier)
		head_judged = true
		out.append([-1, head_verdict])

	for i in range(tick_ends.size()):
		if verdicts[i] != "":
			continue
		if _window_closed[i] == 0:
			if now < tick_ends[i]:
				continue
			_window_closed[i] = 1
			_close_window(i, lanes, out)
		if verdicts[i] == "":
			_resolve_waiting(i, now, lanes, out)
	return out


## 这一段结束时把还没有结果的 tick 收尾。正常流程中 step() 已让全部 tick 落定，
## 这里把 now 推到长按结束，保证兜底走的是同一套判定。
func finish(now: float, lanes: HoldLaneState) -> Array:
	return step(maxf(now, end_time), lanes)


## 画面反馈用的脱离时长（秒）。还没到开头时刻时按 0 处理；覆盖范围内有轨道按住
## 或刚松手时为 0。松手后从最近一次松手时刻起算，开头按下过时以按下时刻为起点；
## 从未按下过时从长按开头起算。与 tick 观测的 r 使用同一套计时规则。
func release_time_at(t: float, lanes: HoldLaneState) -> float:
	if lanes == null or t < head_time:
		return 0.0
	if lanes.any_held(t):
		return 0.0
	var reset_applies := _reset_time != NO_RESET and t > _reset_time + TIME_UNITS.EPS_SEC
	var floor_time := _reset_time if reset_applies else head_time
	if t > floor_time + TIME_UNITS.EPS_SEC:
		var history: Array = lanes.held_intervals_between(floor_time, t)
		if not history.is_empty():
			return maxf(0.0, t - float(history[history.size() - 1][1]))
	return maxf(0.0, t - floor_time)


## 画面反馈用的脱离进度 0..1：脱离时长达到开头时刻的一拍时长 B 时为 1。
func release_progress_at(t: float, lanes: HoldLaneState) -> float:
	return clampf(release_time_at(t, lanes) / maxf(1e-9, beat_sec), 0.0, 1.0)


func _settle(index: int, verdict: String, out: Array) -> void:
	if verdicts[index] != "":
		return
	verdicts[index] = verdict
	judged_count += 1
	out.append([index, verdict])


## 观测窗口中实际参与统计的起点。开头按下时刻之前结束的 tick 不受影响。
func _observation_start(index: int) -> float:
	var start := tick_starts[index]
	if _reset_time != NO_RESET and tick_ends[index] > _reset_time + TIME_UNITS.EPS_SEC:
		return maxf(start, _reset_time)
	return start


## tick 观测窗口结束：从轨道时间线精确统计窗口内的按住区间，给出首个结果或进入等待。
func _close_window(index: int, lanes: HoldLaneState, out: Array) -> void:
	var end := tick_ends[index]
	var start := _observation_start(index)
	if start >= end - TIME_UNITS.EPS_SEC:
		# 窗口长度不超过浮点容差，无法按时间戳分辨按下与松手，按全程按住结算。
		min_release[index] = 0.0
		max_release[index] = 0.0
		was_held[index] = 1
		_settle(index, "Exact+", out)
		return

	var intervals: Array = lanes.held_intervals_between(start, end)
	var gaps: Array = []
	var cursor := start
	for item in intervals:
		var a := float(item[0])
		var b := float(item[1])
		if a > cursor + TIME_UNITS.EPS_SEC:
			gaps.append([cursor, a])
		if b > cursor:
			cursor = b
	if end > cursor + TIME_UNITS.EPS_SEC:
		gaps.append([cursor, end])

	var seen := not intervals.is_empty()
	was_held[index] = 1 if seen else 0
	if gaps.is_empty():
		min_release[index] = 0.0
		max_release[index] = 0.0
		_settle(index, "Exact+", out)
		return

	# r 的起点：开头按下过就从按下时刻起算，否则从长按开头起算。
	var reset_applies := _reset_time != NO_RESET and end > _reset_time + TIME_UNITS.EPS_SEC
	var floor_time := _reset_time if reset_applies else head_time
	var lo := INF
	var hi := -1.0
	if seen:
		lo = 0.0
		hi = 0.0
	for gap in gaps:
		var a := float(gap[0])
		var b := float(gap[1])
		var ra := _unheld_elapsed_at(a, floor_time, lanes)
		var rb := ra + (b - a)
		if ra < lo:
			lo = ra
		if rb > hi:
			hi = rb
	min_release[index] = lo
	max_release[index] = hi

	if seen:
		_settle(index, "Near", out)
		return
	if hi + TIME_UNITS.EPS_SEC >= beat_sec:
		_settle(index, "Break", out)
	# 否则保持未落定，由 _resolve_waiting 等待下一次按住、r 达到 B 或长按结束。


## 某个未按住时刻的 r。floor_time 是开始计时的基准：有开头重置时为开头按下时刻，
## 否则为长按开头。在 [floor_time, t) 里找最近一次按住的结束时刻，没有则从 floor_time 起算。
func _unheld_elapsed_at(t: float, floor_time: float, lanes: HoldLaneState) -> float:
	var history: Array = lanes.held_intervals_between(floor_time, t)
	if not history.is_empty():
		return maxf(0.0, t - float(history[history.size() - 1][1]))
	return maxf(0.0, t - floor_time)


## 全程未按住的 tick 的等待结算。严格复现方案：比较首次有效按住的时刻和 r 达到 B 的
## 时刻；r 先到时差不超过浮点容差就按长松手 Break，按住先到或长按先结束则 Near。
func _resolve_waiting(index: int, now: float, lanes: HoldLaneState, out: Array) -> void:
	var end := tick_ends[index]
	var limit := minf(now, end_time)
	if limit < end - TIME_UNITS.EPS_SEC:
		return
	var reach_time := end + (beat_sec - max_release[index])
	# 从窗口结束时刻起第一次有效按住；窗口结束时刻本身的按下属于等待分支的下一次按下。
	var first_held := INF
	var intervals: Array = lanes.held_intervals_between(end, limit)
	if not intervals.is_empty():
		first_held = float(intervals[0][0])
	elif lanes.any_held(limit):
		first_held = limit

	if first_held != INF:
		if reach_time <= first_held + TIME_UNITS.EPS_SEC and reach_time <= end_time + TIME_UNITS.EPS_SEC:
			_settle(index, "Break", out)
		else:
			_settle(index, "Near", out)
		return
	if reach_time <= end_time + TIME_UNITS.EPS_SEC and now + TIME_UNITS.EPS_SEC >= reach_time:
		_settle(index, "Break", out)
	elif now + TIME_UNITS.EPS_SEC >= end_time:
		_settle(index, "Near", out)
