class_name SpeedGroup
extends RefCounted

## 速度组：与编辑器「演示视图」完全同一套变速位置语义
## （编辑器侧实现见 editor/src/model/speed.py::SpeedGroup）。
##
## 物件的判定时刻一定落在判定线上，它在其它时刻的位置由所属速度组的流速反推：
##
##     D(t) = ∫_t^{t_judge} v(u) du
##
## * v 是流速倍率（默认 1.0），可以为 0（物件停住）或负数（反向运动）；
## * 编辑器按**拍**积分，每拍秒数由 BPM 列表给出；播放器的时间轴本来就是秒，
##   每拍秒数已经折算进来，所以这里直接按秒积分 —— v ≡ 1 时 D 就等于两时刻的
##   秒数差，与原来「固定流速 × 剩余时间」的结果完全一致；
## * 距离统一用毫秒表示（scroll_ms），与编辑器的 scroll_ms 同量纲。
##
## 流速列表按「从某一时刻起保持常量」分段存放，并缓存段起点与累计积分
## （∫_0^{段起点} v），因此任意时刻的查询都是 O(log 段数)；整条列表恒为 1.0 时
## 走 is_identity() 快速路径，连积分都不做。

# [[start_sec, multiplier], ...]，按 start_sec 升序，第一段必定从 0 秒开始
var segments: Array = []

var _starts: PackedFloat64Array = PackedFloat64Array()
var _cumulative: PackedFloat64Array = PackedFloat64Array()
var _identity: bool = true
var _min_multiplier: float = 1.0


func _init(initial: Array = []) -> void:
	set_segments(initial)


## 规整流速列表：排序 -> 同一时刻保留最后一条 -> 保证非空且第一段从 0 秒起。
## 与编辑器 segments.normalize_segments 的行为一致。
func set_segments(raw: Array) -> void:
	var cleaned: Array = []
	for item in raw:
		var start := 0.0
		var multiplier := 1.0
		if item is Vector2:
			start = float(item.x)
			multiplier = float(item.y)
		elif item is Array and item.size() >= 2:
			start = float(item[0])
			multiplier = float(item[1])
		elif item is Dictionary:
			start = float(item.get("start_sec", item.get("start_beat", 0.0)))
			multiplier = float(item.get("multiplier", 1.0))
		else:
			continue
		cleaned.append([maxf(0.0, start), multiplier])
	cleaned.sort_custom(func(a, b): return a[0] < b[0])

	var unique: Array = []
	for seg in cleaned:
		if not unique.is_empty() and absf(float(unique[-1][0]) - float(seg[0])) < 1e-9:
			unique[-1] = seg                      # 同一时刻只保留最后一条
		else:
			unique.append(seg)
	if unique.is_empty():
		unique = [[0.0, 1.0]]
	# 第一段挪到第 0 秒（编辑器 to_zero 的同样处理）
	unique[0] = [0.0, float(unique[0][1])]

	segments = unique
	_rebuild_caches()


func _rebuild_caches() -> void:
	_starts = PackedFloat64Array()
	_cumulative = PackedFloat64Array()
	_identity = true
	_min_multiplier = INF
	var running := 0.0
	for i in segments.size():
		var start := float(segments[i][0])
		var multiplier := float(segments[i][1])
		if i > 0:
			running += (start - float(segments[i - 1][0])) * float(segments[i - 1][1])
		_starts.append(start)
		_cumulative.append(running)
		if absf(multiplier - 1.0) > 1e-9:
			_identity = false
		_min_multiplier = minf(_min_multiplier, multiplier)
	if _min_multiplier == INF:
		_min_multiplier = 1.0


# ------------------------------------------------------------------ 查询
## 整条流速列表恒为 1.0：位置就等于时间差，可以跳过积分（快速路径）。
func is_identity() -> bool:
	return _identity


## 整条列表里的最小倍率（可能为负 = 反向），用于生成/剔除时的廉价边界估计。
func min_multiplier() -> float:
	return _min_multiplier


func segment_count() -> int:
	return _starts.size()


## t 落在第几段；早于第一段时返回 0。二分查找，O(log 段数)。
func segment_index_at(t: float) -> int:
	var count := _starts.size()
	if count == 0 or t < _starts[0]:
		return 0
	var low := 0
	var high := count - 1
	var best := 0
	while low <= high:
		@warning_ignore("integer_division")
		var mid := (low + high) / 2
		if _starts[mid] <= t + 1e-12:
			best = mid
			low = mid + 1
		else:
			high = mid - 1
	return best


func multiplier_at(t: float) -> float:
	return float(segments[segment_index_at(t)][1])


## ∫_0^{t} v(u) du。t < 0 时按第一段的倍率线性外推（与编辑器一致）。
func cumulative(t: float) -> float:
	if t < 0.0:
		return t * float(segments[0][1])
	var index := segment_index_at(t)
	return _cumulative[index] + (t - _starts[index]) * float(segments[index][1])


## ∫_{from}^{to} v(u) du，正数表示向判定线上方（未来侧）移动。
func distance(from_sec: float, to_sec: float) -> float:
	return cumulative(to_sec) - cumulative(from_sec)


## ∫_{from}^{to} v(u) du 的毫秒表示 —— 与编辑器 SpeedGroup.scroll_seconds 同义。
func scroll_ms(from_sec: float, to_sec: float) -> float:
	if _identity:
		return (to_sec - from_sec) * 1000.0
	return distance(from_sec, to_sec) * 1000.0


## (from, to) 内的段起点（按时间升序）：流速跳变处是轨迹折点，采样时必须带上。
func segment_starts_between(from_sec: float, to_sec: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if to_sec <= from_sec or _starts.is_empty():
		return out
	var index := segment_index_at(from_sec) + 1
	while index < _starts.size():
		var value := _starts[index]
		if value >= to_sec:
			break
		if value > from_sec + 1e-12:
			out.append(value)
		index += 1
	return out


func describe() -> String:
	var parts := PackedStringArray()
	for seg in segments:
		parts.append("%.3fs×%.3f" % [float(seg[0]), float(seg[1])])
	return "SpeedGroup[%s]" % ", ".join(parts)


static func identity() -> SpeedGroup:
	return SpeedGroup.new([[0.0, 1.0]])
