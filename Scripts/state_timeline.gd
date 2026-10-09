class_name StateTimeline
extends RefCounted

## 一个布尔状态的时间线：记录 [时刻, 是否处于"保持"状态] 的跳变点。
## 两种用法共用同一套查询：
##   * 地面长按：状态 = 该轨按键是否按下；
##   * 空域：状态 = 鼠标是否停在空域左右边界之内。
##
## 判定需要"某个区间内是否进入过 / 是否离开过 / 区间结束时是什么状态"，
## 用跳变点查询比每帧采样更精确，也不受帧率影响（键盘事件本身就是跳变；
## 鼠标区域状态由调用方每帧采样一次后写入）。
##
## 只保留最近 HISTORY_SECONDS 秒，避免长时间游玩后无限增长。

const HISTORY_SECONDS := 20.0

var _times: PackedFloat64Array = PackedFloat64Array()
var _downs: PackedByteArray = PackedByteArray()


## 记录一次跳变（同一状态重复调用会被忽略）
func record(time: float, down: bool) -> void:
	var count := _times.size()
	var flag: int = 1 if down else 0
	if count > 0 and time < _times[count - 1] - 1e-9:
		return                                     # 时间倒流（理论上不会）：丢弃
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


## t 时刻是否处于"保持"状态（第一条记录之前视为未保持）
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


## (t0, t1] 内是否有进入（按下 / 进入区域）跳变
func pressed_between(t0: float, t1: float) -> bool:
	return _has_transition(t0, t1, 1)


## (t0, t1] 内是否有离开（松开 / 离开区域）跳变
func released_between(t0: float, t1: float) -> bool:
	return _has_transition(t0, t1, 0)


func _has_transition(t0: float, t1: float, flag: int) -> bool:
	for i in _times.size():
		if _times[i] <= t0 + 1e-9:
			continue
		if _times[i] > t1 + 1e-9:
			break
		if _downs[i] == flag:
			return true
	return false


## ≤ t 的最近一次"离开"时刻；没有则返回 -1
func last_release_at_or_before(t: float) -> float:
	var found := -1.0
	for i in _times.size():
		if _times[i] > t + 1e-9:
			break
		if _downs[i] == 0:
			found = _times[i]
	return found


## [t0, t1] 内最早的"进入"时刻；没有则返回 -1
func first_press_between(t0: float, t1: float) -> float:
	for i in _times.size():
		if _times[i] < t0 - 1e-9:
			continue
		if _times[i] > t1 + 1e-9:
			break
		if _downs[i] == 1:
			return _times[i]
	return -1.0


## [t0, t1] 内处于"保持"状态的总时长：按跳变点精确积分（跳变点之间状态恒定）。
## 空域/禁区的区间判定用它算"这个区间里到底保持了多少"。
func held_duration(t0: float, t1: float) -> float:
	if t1 <= t0:
		return 0.0
	var total := 0.0
	var cursor := t0
	var held := state_at(t0)
	for i in _times.size():
		var t := _times[i]
		if t <= t0 + 1e-9:
			continue
		if t >= t1 - 1e-9:
			break
		if held:
			total += t - cursor
		cursor = t
		held = _downs[i] == 1
	if held:
		total += t1 - cursor
	return clampf(total, 0.0, t1 - t0)


func describe() -> String:
	var parts := PackedStringArray()
	for i in _times.size():
		parts.append("%.3f%s" % [_times[i], "↓" if _downs[i] == 1 else "↑"])
	return " ".join(parts)
