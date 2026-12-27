class_name SpeedGroup
extends RefCounted

## 速度组：与编辑器「演示视图」完全同一套变速位置语义
##
##
## 物件的判定时刻一定落在判定线上，它在其它时刻的位置由所属速度组的流速反推：
##
##  D(t) = ∫_t^{t_judge} v(u) du
##
## * v 是流速倍率，可以为 0或负数；
## * 编辑器按**拍**积分，每拍秒数由 BPM 列表给出；播放器的时间轴使用秒，
##  每拍秒数已经折算进来，因此这里直接按秒积分。v ≡ 1 时 D 等于两时刻的
##  秒数差，也与「固定流速 × 剩余时间」的计算结果一致；
## * 距离统一用毫秒表示，与编辑器的 scroll_ms 同量纲。
##
## 流速列表按「从某一时刻起保持常量」分段存放，并缓存段起点与累计积分
## 因此任意时刻的查询都是 O(log 段数)；整条列表恒为 1.0 时
## 走 is_identity() 快速路径，连积分都不做。

# [[start_sec, multiplier], ...]，按 start_sec 升序，第一段必定从 0 秒开始
var segments: Array = []

var _starts: PackedFloat64Array = PackedFloat64Array()
var _cumulative: PackedFloat64Array = PackedFloat64Array()
var _identity: bool = true


func _init(initial: Array = []) -> void:
	set_segments(initial)


## 规整流速列表：排序 -> 同一时刻保留最后一条 -> 保证非空且第一段从 0 秒起。
## 负时刻的流速定义只参与确定 0 时刻的初始流速，更早的分段全部丢弃；
## 0 秒之前按初始流速恒速处理。
static func normalized_segments(raw: Array) -> Array:
	var cleaned: Array = []
	var order := 0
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
		cleaned.append([start, multiplier, order])
		order += 1
	cleaned.sort_custom(func(a, b):
		if float(a[0]) == float(b[0]):
			return int(a[2]) < int(b[2])
		return float(a[0]) < float(b[0]))

	var unique: Array = []
	for seg in cleaned:
		var entry: Array = [float(seg[0]), float(seg[1])]
		if not unique.is_empty() and absf(float(unique[-1][0]) - float(entry[0])) < 1e-9:
			unique[-1] = entry                     # 同一时刻只保留最后一条
		else:
			unique.append(entry)
	if unique.is_empty():
		return [[0.0, 1.0]]

	# 0 时刻生效的段是最后一条起点不晚于 0 的定义。
	var base := -1
	for i in unique.size():
		if float(unique[i][0]) <= 1e-9:
			base = i
		else:
			break
	if base < 0:
		# 所有定义都在 0 之后：第一段覆盖起始时刻，与编辑器规整规则一致。
		unique[0] = [0.0, float(unique[0][1])]
		return unique

	var out: Array = [[0.0, float(unique[base][1])]]
	for i in range(base + 1, unique.size()):
		if float(unique[i][0]) > 1e-9:
			out.append([float(unique[i][0]), float(unique[i][1])])
	return out


func set_segments(raw: Array) -> void:
	segments = normalized_segments(raw)
	_rebuild_caches()


func _rebuild_caches() -> void:
	_starts = PackedFloat64Array()
	_cumulative = PackedFloat64Array()
	_identity = true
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


# ------------------------------------------------------------------ 查询
## 整条流速列表恒为 1.0：位置就等于时间差，可以跳过积分。
func is_identity() -> bool:
	return _identity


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


## ∫_0^{t} v(u) du。t < 0 时按 0 时刻的初始倍率线性外推。
func cumulative(t: float) -> float:
	if t < 0.0:
		return t * float(segments[0][1])
	var index := segment_index_at(t)
	return _cumulative[index] + (t - _starts[index]) * float(segments[index][1])


## ∫_{from}^{to} v(u) du，正数表示向判定线上方移动。
func distance(from_sec: float, to_sec: float) -> float:
	return cumulative(to_sec) - cumulative(from_sec)


## ∫_{from}^{to} v(u) du 的毫秒表示 —— 与编辑器 SpeedGroup.scroll_seconds 同义。
func scroll_ms(from_sec: float, to_sec: float) -> float:
	if _identity:
		return (to_sec - from_sec) * 1000.0
	return distance(from_sec, to_sec) * 1000.0


## (from, to) 内的段起点：流速跳变处是轨迹折点，采样时必须带上。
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
