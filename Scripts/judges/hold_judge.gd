class_name HoldJudge
extends RefCounted

## 地面长按的判定器：把一段时间切成**每半拍一个判定区间**，逐区间判定。
## 状态源 = 该轨按键是否按下（由主程序维护的 StateTimeline 提供）。
## 空域 / 禁区不用本类 —— 规则不同（没有开头点击、没有 Near、不做延后，见 arc_judge.gd）。
##
## 开头点击（由主程序把"这次按下"派发过来，见 on_press）：
##   |误差| ≤ 25ms -> Exact+，≤ 50ms -> Exact，≤ 125ms -> Near，≤ 300ms -> Break；
##   窗口内一次按下都没有 -> Break（±300ms 走完时，或这一段结束时）。
##   * 按得太早（误差为负）：**第一个判定区间提前到按下时刻开始**；
##   * 按得太晚：第一个判定区间不延迟开始（仍按拍网格）。
##
## 区间判定（状态 = 按下）：
## 1. 区间内没有离开，且区间内处于保持状态            -> Exact+
## 2. 区间内出现离开，但区间**结束时**处于保持状态      -> Near
## 3. 区间内出现离开且结束时未保持，或区间内完全没进入   -> 该区间**延后判定**
##    （延后不影响后续区间的开始/结束时刻；松手时长只算最近一次离开）
## 4. 延后区间的收尾：
##    * 离开时长 < RELEASE_GRACE 时重新进入 -> **第一个**延后区间 Near，其余 Break；
##    * 离开时长达到 RELEASE_GRACE         -> 所有延后区间 Break；
##    * 这一段结束时立即收尾，按**当前**离开时长给判定（同上两条）。
##
## verdict 取值："Exact+" / "Exact" / "Near" / "Break"；"" 表示还没判。

const RELEASE_GRACE := 0.2      # 离开（松手）时长上限（秒）
# 开头点击判定窗（与单键完全一致）
const HEAD_EXACT_PLUS := 0.025
const HEAD_EXACT := 0.050
const HEAD_NEAR := 0.125
const HEAD_WINDOW := 0.300

var intervals: Array = []        # [[start_sec, end_sec], ...] 按时间升序
var verdicts: Array = []         # 与 intervals 等长；"" = 未判
var judged_count: int = 0        # 已判定的区间数
var head_time: float = 0.0
var head_verdict: String = ""
var head_judged: bool = false
var head_shifted: bool = false   # 第一个区间是否因为"按太早"提前开始

var _next: int = 0               # 下一个待判定的区间下标
var _deferred: Array = []        # 已延后、等待收尾的区间下标（按时间升序）
var _release_anchor: float = -1.0
var _history: StateTimeline = null


func setup(interval_list: Array, start_sec: float = 0.0) -> void:
	intervals = interval_list.duplicate(true)
	head_time = start_sec
	verdicts = []
	verdicts.resize(intervals.size())
	verdicts.fill("")
	judged_count = 0
	head_verdict = ""
	head_judged = false
	head_shifted = false
	_next = 0
	_deferred = []
	_release_anchor = -1.0


func is_finished() -> bool:
	return head_judged and judged_count >= intervals.size()


## 主程序派发一次"开头点击"；返回本帧新产生的判定（下标 -1 = 开头点击）
func on_press(press_time: float) -> Array:
	var out: Array = []
	if head_judged:
		return out
	var diff := press_time - head_time
	var magnitude := absf(diff)
	if magnitude > HEAD_WINDOW:
		return out                      # 派发逻辑不会送到窗口外的按下；真发生就当没按
	if magnitude <= HEAD_EXACT_PLUS:
		_set_head("Exact+", out)
	elif magnitude <= HEAD_EXACT:
		_set_head("Exact", out)
	elif magnitude <= HEAD_NEAR:
		_set_head("Near", out)
	else:
		_set_head("Break", out)
	# 按得太早：第一个判定区间提前到按下时刻开始；按太晚则不动
	if diff < 0.0 and not intervals.is_empty() and press_time < float(intervals[0][0]):
		intervals[0][0] = press_time
		head_shifted = true
	return out


## 推进到 now；返回本帧新产生的判定 [[下标, verdict], ...]，下标 -1 表示开头点击
func step(now: float, history: StateTimeline) -> Array:
	_history = history
	var out: Array = []
	# 开头点击：窗口走完还没有按下 -> Break（命中由 on_press 负责）
	if not head_judged and now > head_time + HEAD_WINDOW:
		_set_head("Break", out)
	# 区间按拍网格推进：即使有区间被延后，也不能挡住后面的区间
	while _next < intervals.size() and now >= float(intervals[_next][1]) - 1e-9:
		_evaluate(_next, out)
		_next += 1
	_resolve_deferred(now, out)
	return out


## 这一段结束（到达末尾）时调用：收尾所有区间与延后判定
func finish(now: float, history: StateTimeline) -> Array:
	_history = history
	var out: Array = []
	# 这一段结束了：开头点击必须有个说法 —— 即便 ±300ms 窗口还没走完
	# （持续时间不足 300ms 的长按 + 玩家始终没按）也要判掉，
	# 否则这一个判定点会凭空消失，实际判定数量就和"总判定点"对不上。
	#
	# 这里**一律 Break**、不再回头看历史：能命中早在窗口内、长按结束前就被
	# step() 判掉了（step 每帧都会查同一个窗口），走到这里就说明玩家没在
	# "窗口内且长按结束前"按下 —— 也不该把别人的按键或已经用过的一次按下再算一遍。
	if not head_judged:
		_set_head("Break", out)
	while _next < intervals.size():
		_evaluate(_next, out)
		_next += 1
	if not _deferred.is_empty():
		# 结束时立即收尾：按"当前离开时长"给判定
		var held_now: bool = history.state_at(now)
		var release_duration := 0.0
		if not held_now:
			release_duration = (now - _release_anchor) if _release_anchor >= 0.0 else RELEASE_GRACE
		_close_deferred(release_duration < RELEASE_GRACE, out)
	return out


# ------------------------------------------------------------------ 内部
func _set_head(verdict: String, out: Array) -> void:
	head_verdict = verdict
	head_judged = true
	out.append([-1, verdict])


func _evaluate(index: int, out: Array) -> void:
	var start_sec := float(intervals[index][0])
	var end_sec := float(intervals[index][1])
	var held_in_interval: bool = _history.state_at(start_sec) or _history.pressed_between(start_sec, end_sec)
	var left_in_interval: bool = _history.released_between(start_sec, end_sec)
	var held_at_end: bool = _history.state_at(end_sec)
	if not held_in_interval:
		_defer(index, start_sec, end_sec)         # 区间内完全没有进入保持状态
	elif left_in_interval and not held_at_end:
		_defer(index, start_sec, end_sec)         # 离开了，且结束时仍未保持
	elif left_in_interval:
		_set_verdict(index, "Near", out)          # 离开过，但结束时已经回到保持状态
	else:
		_set_verdict(index, "Exact+", out)        # 全程保持


func _defer(index: int, start_sec: float, end_sec: float) -> void:
	_deferred.append(index)
	# 离开时长从最近一次"离开"算起；本区间内一次都没进入过时，从区间起点算起
	var anchor := _history.last_release_at_or_before(end_sec)
	if anchor < start_sec - 1e-9:
		anchor = start_sec
	_release_anchor = maxf(_release_anchor, anchor)


func _resolve_deferred(now: float, out: Array) -> void:
	if _deferred.is_empty() or _release_anchor < 0.0:
		return
	var release_duration := now - _release_anchor
	if release_duration >= RELEASE_GRACE:
		# 离开已经达到上限：所有延后区间 Break
		_close_deferred(false, out)
		return
	if _history.state_at(now):
		# 在 200ms 内回到保持状态：第一个延后区间 Near，其余 Break
		_close_deferred(true, out)


## 收尾延后区间：grace_ok = 离开时长还在允许范围内
func _close_deferred(grace_ok: bool, out: Array) -> void:
	var is_first := true
	for index in _deferred:
		_set_verdict(int(index), "Near" if (grace_ok and is_first) else "Break", out)
		is_first = false
	_deferred = []


func _set_verdict(index: int, verdict: String, out: Array) -> void:
	if index < 0 or index >= verdicts.size():
		return
	if verdicts[index] != "":
		return
	verdicts[index] = verdict
	judged_count += 1
	out.append([index, verdict])
