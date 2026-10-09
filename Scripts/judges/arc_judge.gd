class_name ArcJudge
extends RefCounted

## 空域 / 禁区的区间判定机（与长按的 HoldJudge **不是**一套规则）。
##
## 规则：每半拍一个判定区间，区间结束时立刻结算，只看两件事 ——
##   * 完成度：区间内处于"保持"状态的时长 ≥ 30% × 区间长度；
##   * 宽限：区间内"离开"的总时长 ≤ 200ms。
## 两条同时满足 -> **Exact+**，否则 -> **Break**，没有 Near、没有中间档。
##
## 两个条件都是"离开时长"的函数，所以实现上只算一次 away：
##   完成度 ≥ 30%  <=>  away ≤ 70% × 区间长度；
##   宽限           <=>  away ≤ 200ms。
##
## 与长按的三处不同（有意为之）：
##   * 没有开头点击判定；
##   * **不做延后判定**：away 只统计"区间内部"的离开，不跨区间累计，也不等区间
##     结束之后的重新进入 —— 区间到点即判；
##   * 没有 Near：区间内离开过就只剩 Exact+ / Break 两种结果。
##
## "保持"状态由调用方写入 StateTimeline。空域 = 鼠标停在区域内，
## 禁区取反（见 ForbiddenJudge）。

## 区间内至少要完成的占比
const MIN_HOLD_RATIO := 0.3
## 区间内允许的"离开"总时长上限（秒）
const MAX_AWAY_SEC := 0.2

var intervals: Array = []        # [[start_sec, end_sec], ...] 按时间升序
var verdicts: Array = []         # 与 intervals 等长；"" = 未判
var judged_count: int = 0

var _next: int = 0               # 下一个待判定的区间下标


func setup(interval_list: Array) -> void:
	intervals = interval_list.duplicate(true)
	verdicts = []
	verdicts.resize(intervals.size())
	verdicts.fill("")
	judged_count = 0
	_next = 0


func is_finished() -> bool:
	return judged_count >= intervals.size()


## 鼠标此刻位于区域内时，算不算"保持" —— 空域算，禁区取反
func held_state(inside: bool) -> bool:
	return inside


## 画面上要不要给"危险"配色 —— 空域 = 不在区域内，禁区 = 停在区域内
func danger_state(inside: bool) -> bool:
	return not inside


## 推进到 now；返回本帧新产生的判定 [[下标, verdict], ...]
func step(now: float, history: StateTimeline) -> Array:
	var out: Array = []
	while _next < intervals.size() and now >= float(intervals[_next][1]) - 1e-9:
		_evaluate(_next, history, out)
		_next += 1
	return out


## 这一段结束（到末尾）时调用：把还没判的区间按同一条规则收尾
func finish(now: float, history: StateTimeline) -> Array:
	var out: Array = []
	while _next < intervals.size():
		_evaluate(_next, history, out)
		_next += 1
	return out


func _evaluate(index: int, history: StateTimeline, out: Array) -> void:
	var start_sec := float(intervals[index][0])
	var end_sec := float(intervals[index][1])
	var length := maxf(0.0, end_sec - start_sec)
	# 区间内"离开"的总时长 = 区间长度 − 区间内保持的总时长
	var away := maxf(0.0, length - history.held_duration(start_sec, end_sec))
	var ok := length > 0.0 \
		and away <= length * (1.0 - MIN_HOLD_RATIO) + 1e-9 \
		and away <= MAX_AWAY_SEC + 1e-9
	_set_verdict(index, "Exact+" if ok else "Break", out)


func _set_verdict(index: int, verdict: String, out: Array) -> void:
	if index < 0 or index >= verdicts.size():
		return
	if verdicts[index] != "":
		return
	verdicts[index] = verdict
	judged_count += 1
	out.append([index, verdict])
