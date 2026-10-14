class_name StateTimeline
extends RefCounted

## 一个布尔状态的时间线：记录 [时刻, 是否处于"保持"状态] 的跳变点。
## 两种用法共用同一套查询：
##  * 地面长按：状态 = 该轨按键是否按下；
##  * 空域 / 禁区：状态 = 鼠标是否停在判定带之内（禁区取反）。
##
## 判定需要三种查询，都按跳变点算（跳变点由调用方逐帧写入）：
##  * state_at()                  —— 此刻是否处于保持状态；
##  * last_event_at_or_before()   —— 最近一次按下/抬起事件（长按 tick 的松手宽容用）；
##  * transition_times_between()  —— 区间内的全部跳变（连崩状态机按这些时刻分段积分）。
##
## 只保留最近 HISTORY_SECONDS 秒，避免长时间游玩后无限增长。

const HISTORY_SECONDS := 20.0

var _times: PackedFloat64Array = PackedFloat64Array()
var _downs: PackedByteArray = PackedByteArray()


## 记录一次跳变
func record(time: float, down: bool) -> void:
	var count := _times.size()
	var flag: int = 1 if down else 0
	if count > 0 and time < _times[count - 1] - 1e-9:
		return                                     # 时间倒流：丢弃
	if count > 0 and _downs[count - 1] == flag:
		return                                     # 状态没变
	_times.append(time)
	_downs.append(flag)


## 丢弃过老的历史；保留一个早于窗口的基准点，保证 state_at 仍然正确
func prune(now: float) -> void:
	var keep_from := 0
	while keep_from + 2 < _times.size() and _times[keep_from + 1] < now - HISTORY_SECONDS:
		keep_from += 1
	if keep_from > 0:
		_times = _times.slice(keep_from)
		_downs = _downs.slice(keep_from)


func clear() -> void:
	_times.clear()
	_downs.clear()


## t 时刻是否处于"保持"状态
func state_at(t: float) -> bool:
	var best := -1
	for i in _times.size():
		if _times[i] <= t + 1e-9:
			best = i
		else:
			break
	if best < 0:
		return false
	return _downs[best] == 1


## ≤ t 的最近一次跳变时刻（按下 / 抬起都算）；没有则返回 -INF。
## 对应原版轨道状态里的 _nfA（按下、抬起那一刻各写一次的事件时刻），
## 长按 tick 的"松手宽容"要用它当输入时刻。
func last_event_at_or_before(t: float) -> float:
	var found := -INF
	for i in _times.size():
		if _times[i] > t + 1e-9:
			break
		found = _times[i]
	return found


## (t0, t1] 内的全部跳变时刻（升序）。连崩状态机按这些时刻分段积分，
## 于是"离开多久"是精确值，而不是按帧采样出来的近似值。
func transition_times_between(t0: float, t1: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for i in _times.size():
		var t := _times[i]
		if t <= t0 + 1e-9:
			continue
		if t > t1 + 1e-9:
			break
		out.append(t)
	return out


func describe() -> String:
	var parts := PackedStringArray()
	for i in _times.size():
		parts.append("%.3f%s" % [_times[i], "↓" if _downs[i] == 1 else "↑"])
	return " ".join(parts)
