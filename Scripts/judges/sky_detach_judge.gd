extends RefCounted

const TIME_UNITS = preload("res://Scripts/time_units.gd")

## 空域或禁区其中一类的类别级判定状态。空域和禁区各持有一份，不共用计时。
##
## 脱离时长 T 是该类别所有活跃物件共用的量。活跃物件指当前正在经历的物件，
## 即 start_time <= t < end_time；还没到的物件不参与计算。
## 正常状态：所有活跃物件都合规时 T 立即归零；否则 T 每时刻增加不合规物件个数乘以
## 时间。T 达到 DETACH_LIMIT（200ms）后进入罚时。
## 罚时状态：所有活跃物件都合规时 T 按 RECOVER_RATE 下降，否则按不合规个数增加并
## 封顶 200ms；T 降到 0 时罚时结束。没有活跃物件时 T 与罚时状态一起清零。
##
## 每个物件的合规位置由 ArcJudge 给出，逐 tick 的是否见过合法状态、最大脱离时长和结束标志
## 也存在 ArcJudge 里。本类按鼠标事件时间推进：鼠标位置在两次采样之间保持不变，
## 逐个切分到物件起止、tick 结束以及 T 达到 200ms / 0 的时刻，不用渲染帧时长近似。
## tick 的 seen 是窗口内所属物件合法 bool 曾为 true 的锁存值；窗口结束时的优先级
## 为 seen -> Exact+，其次 max 达到 200ms -> Break。两者都没有则等待：所属物件合法
## 时立即 Exact+，进入罚时或所属物件结束时 Break。

## 脱离时长达到该值进入罚时，也是 tick 观测脱离时长的上限，单位秒。
const DETACH_LIMIT := 0.2
## 罚时期间全部合规时脱离时长的下降速率，200ms 降到 0 需要 600ms。
const RECOVER_RATE := 1.0 / 3.0

var detach_time: float = 0.0
var in_penalty: bool = false
var penalty_entries: int = 0

var _judges: Array = []
var _time: float = 0.0
var _cursor_x: float = 0.0
var _autoplay: bool = false
var _started: bool = false
var _start_events: Array = []
var _end_events: Array = []
var _tick_events: Array = []
var _start_ptr: int = 0
var _end_ptr: int = 0
var _tick_ptr: int = 0
var _active: Array = []


func reset() -> void:
	_judges.clear()
	_time = 0.0
	_cursor_x = 0.0
	_autoplay = false
	_started = false
	detach_time = 0.0
	in_penalty = false
	penalty_entries = 0
	_start_events = []
	_end_events = []
	_tick_events = []
	_start_ptr = 0
	_end_ptr = 0
	_tick_ptr = 0
	_active = []


func register(judge: ArcJudge) -> void:
	_judges.append(judge)


## 一局开始：确定歌曲时间基准与鼠标初始位置。登记在前，begin 在后。
func begin(time: float, cursor_x: float, autoplay: bool) -> void:
	_time = time
	_cursor_x = cursor_x
	_autoplay = autoplay
	_started = true
	detach_time = 0.0
	in_penalty = false
	penalty_entries = 0
	_build_events()
	_sync_active(time)


## 鼠标位置在时刻点发生变化。可能立即让等待中的 tick 恢复，也可能把 T 归零。
func set_cursor_x(x: float) -> void:
	_cursor_x = x
	if _started:
		_process_point(_time, _active)


## 类别脱离进度 0..1：脱离时长为 0 时为 0，达到脱离上限时为 1。
## 罚时恢复期间 detach_time 按下落速率减少，进度也随之逐渐回落。
func detach_ratio() -> float:
	return clampf(detach_time / DETACH_LIMIT, 0.0, 1.0)


## 在鼠标位置不变的前提下推进到 target。内部会按事件时间切分。
func advance_to(target: float) -> void:
	if not _started:
		return
	if target <= _time + TIME_UNITS.EPS_SEC:
		return
	var guard := 0
	while _time < target - TIME_UNITS.EPS_SEC:
		guard += 1
		if guard > 200000:
			break
		var t := _time
		var active: Array = _active.duplicate()
		var bad := 0
		for idx in active:
			if not _raw_ok(_judges[idx], t):
				bad += 1

		var next_t := target
		if _start_ptr < _start_events.size():
			var start_at: float = float(_start_events[_start_ptr][0])
			if start_at > t + TIME_UNITS.EPS_SEC and start_at < next_t:
				next_t = start_at
		if _end_ptr < _end_events.size():
			var end_at: float = float(_end_events[_end_ptr][0])
			if end_at > t + TIME_UNITS.EPS_SEC and end_at < next_t:
				next_t = end_at
		if _tick_ptr < _tick_events.size():
			var tick_at: float = float(_tick_events[_tick_ptr][0])
			if tick_at > t + TIME_UNITS.EPS_SEC and tick_at < next_t:
				next_t = tick_at

		if not active.is_empty():
			if in_penalty:
				if bad == 0 and detach_time > TIME_UNITS.EPS_SEC:
					var recover_at := t + detach_time / RECOVER_RATE
					if recover_at < next_t:
						next_t = recover_at
			elif bad > 0 and detach_time < DETACH_LIMIT - TIME_UNITS.EPS_SEC:
				var hit_at := t + (DETACH_LIMIT - detach_time) / float(bad)
				if hit_at < next_t:
					next_t = hit_at
		if next_t <= t + TIME_UNITS.EPS_SEC:
			next_t = target

		_advance_interval(t, next_t, active, bad)
		_time = next_t
		_process_point(_time, active)

	if _time < target:
		_time = target
		_process_point(_time, _active)


## 把所有物件的起止与 tick 结束时刻各排成一条时间线，避免每个鼠标子样本都扫描全部物件。
func _build_events() -> void:
	_start_events = []
	_end_events = []
	_tick_events = []
	for i in range(_judges.size()):
		var judge: ArcJudge = _judges[i]
		_start_events.append([judge.start_time, i])
		_end_events.append([judge.end_time, i])
		for k in range(judge.tick_ends.size()):
			_tick_events.append([float(judge.tick_ends[k]), i, k])
	_start_events.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	_end_events.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	_tick_events.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	_start_ptr = 0
	_end_ptr = 0
	_tick_ptr = 0
	_active = []


## 把时间指针推进到 t：加入已开始的物件、移除已结束的物件。
func _sync_active(t: float) -> void:
	while _start_ptr < _start_events.size() \
			and float(_start_events[_start_ptr][0]) <= t + TIME_UNITS.EPS_SEC:
		var started: int = int(_start_events[_start_ptr][1])
		if not _active.has(started):
			_active.append(started)
		_start_ptr += 1
	while _end_ptr < _end_events.size() \
			and float(_end_events[_end_ptr][0]) <= t + TIME_UNITS.EPS_SEC:
		_active.erase(int(_end_events[_end_ptr][1]))
		_end_ptr += 1


## 鼠标此刻是否处于该物件的合规位置，与罚时状态无关。
func _raw_ok(judge: ArcJudge, t: float) -> bool:
	if _autoplay:
		return true
	return judge.legal_state(judge.is_inside(_cursor_x, t))


## 推进一段状态恒定的区间：鼠标位置、活跃集合和罚时标志都不变，T 线性变化。
func _advance_interval(from_t: float, to_t: float, active: Array, bad: int) -> void:
	var dt := to_t - from_t
	if dt <= 0.0:
		return
	var t0 := detach_time
	var was_penalty := in_penalty

	for idx in active:
		var judge: ArcJudge = _judges[idx]
		var legal_now: bool = not was_penalty and _raw_ok(judge, from_t)
		for i in range(judge.tick_ends.size()):
			if judge.verdicts[i] != "" or judge.tick_closed[i] != 0:
				continue
			var a: float = maxf(from_t, judge.tick_starts[i])
			var b: float = minf(to_t, judge.tick_ends[i])
			if b <= a + TIME_UNITS.EPS_SEC:
				continue
			if legal_now:
				judge.tick_seen[i] = 1
			var observed := DETACH_LIMIT
			if not was_penalty:
				if bad == 0:
					observed = 0.0
				else:
					observed = minf(DETACH_LIMIT, t0 + float(bad) * (b - from_t))
			if observed > judge.tick_max[i]:
				judge.tick_max[i] = observed

	if active.is_empty():
		detach_time = 0.0
		in_penalty = false
	elif was_penalty:
		if bad == 0:
			detach_time = maxf(0.0, t0 - RECOVER_RATE * dt)
		else:
			detach_time = minf(DETACH_LIMIT, t0 + float(bad) * dt)
	else:
		if bad == 0:
			detach_time = 0.0
		else:
			detach_time = minf(DETACH_LIMIT, t0 + float(bad) * dt)


## 处理时刻点上的事件：先结算到期的 tick，再处理罚时状态切换，最后结算等待中的 tick。
## interval_active 是刚结束的区间里活跃过的物件下标：只有它们可能有 tick 到期或等待结果。
## tick 结束时刻与物件起止各自按时间排序并用指针推进，不遍历无关物件和 tick。
func _process_point(t: float, interval_active: Array) -> void:
	var previous_active: Array = interval_active.duplicate()
	while _tick_ptr < _tick_events.size() \
			and float(_tick_events[_tick_ptr][0]) <= t + TIME_UNITS.EPS_SEC:
		var event: Array = _tick_events[_tick_ptr]
		_tick_ptr += 1
		var judge: ArcJudge = _judges[int(event[1])]
		var tick_index: int = int(event[2])
		if judge.verdicts[tick_index] != "" or judge.tick_closed[tick_index] != 0:
			continue
		judge.tick_closed[tick_index] = 1
		if judge.tick_seen[tick_index] != 0:
			judge.settle_tick(tick_index, "Exact+")
		elif float(judge.tick_max[tick_index]) >= DETACH_LIMIT - TIME_UNITS.EPS_SEC:
			judge.settle_tick(tick_index, "Break")

	_sync_active(t)
	var active: Array = _active
	var bad := 0
	for idx in active:
		if not _raw_ok(_judges[idx], t):
			bad += 1

	if active.is_empty():
		detach_time = 0.0
		in_penalty = false
	elif in_penalty:
		if detach_time <= TIME_UNITS.EPS_SEC:
			detach_time = 0.0
			in_penalty = false
	else:
		if detach_time >= DETACH_LIMIT - TIME_UNITS.EPS_SEC:
			detach_time = DETACH_LIMIT
			in_penalty = true
			penalty_entries += 1
		elif bad == 0:
			detach_time = 0.0

	_resolve_pending(t, previous_active)
	_resolve_pending(t, active)


## 等待中的 tick：所属物件结束、进入罚时 -> Break；所属物件当前合规 -> Exact+。
func _resolve_pending(t: float, candidates: Array) -> void:
	for idx in candidates:
		var judge: ArcJudge = _judges[idx]
		for i in range(judge.tick_ends.size()):
			if judge.verdicts[i] != "" or judge.tick_closed[i] == 0:
				continue
			if t >= judge.end_time - TIME_UNITS.EPS_SEC:
				judge.settle_tick(i, "Break")
			elif in_penalty:
				judge.settle_tick(i, "Break")
			elif _raw_ok(judge, t):
				judge.settle_tick(i, "Exact+")
