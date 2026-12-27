class_name RunRules
extends RefCounted

## 单局规则中不依赖场景的纯计算：默认滚动跨度、练习范围筛选、长按、空域与禁区的
## tick 时间窗。所有函数只读取传入的谱面数据与 TimingMap，不持有会话状态。

const DEFAULT_SCROLL_SPAN_MS := 1250.0
const TIME_UNITS = preload("res://Scripts/time_units.gd")
const PRACTICE_RANGE_EPS := TIME_UNITS.EPS_SEC
const TICK_WINDOW_EPS := TIME_UNITS.EPS_SEC


## 物件开头时刻的一拍时长（秒）。长按、空域与禁区的 tick 划分和阈值都只用开头
## 时刻的拍长；中段 BPM 变化只通过谱面时间里的实际时长进入判定。
static func beat_sec_at(timing: TimingMap, seconds: float) -> float:
	var bpm: float = 120.0 if timing == null else timing.bpm_at(seconds)
	return 60.0 / maxf(1e-6, bpm)


## 地面长按的 tick 观测时间窗，返回 [开始秒, 结束秒] 数组，绝对歌曲时间、左闭右开。
## 设 B 为开头时刻一拍时长，D 为长按实际时长。每 0.5B 均匀切一个完整 tick，
## 从 head 连续排到 tail；末尾不足 0.5B 的余量不设置 tick。
static func hold_tick_windows(timing: TimingMap, head_sec: float, tail_sec: float) -> Array:
	var out: Array = []
	var duration := tail_sec - head_sec
	if not is_finite(duration) or duration <= 0.0:
		return out
	var tick_sec := 0.5 * beat_sec_at(timing, head_sec)
	if tick_sec <= 1e-12:
		return out
	var count := int(floor((duration + TICK_WINDOW_EPS) / tick_sec))
	count = clampi(count, 0, 100000)
	for i in count:
		var start: float = head_sec + float(i) * tick_sec
		out.append([start, minf(start + tick_sec, tail_sec)])
	return out


## 空域 / 禁区的 tick 观测时间窗，返回 [开始秒, 结束秒] 数组，绝对歌曲时间、左闭右开。
## 开头时刻一拍时长的每半拍为一个窗口，从物件开始均匀切分；最后不足半拍的
## 余量也单独成为一个 tick，结束时刻截到物件末端。
static func sky_tick_windows(timing: TimingMap, start_sec: float, end_sec: float) -> Array:
	var out: Array = []
	var duration := end_sec - start_sec
	if not is_finite(duration) or duration <= 0.0:
		return out
	var tick_sec := 0.5 * beat_sec_at(timing, start_sec)
	if tick_sec <= 1e-12:
		return out
	var count := int(ceil((duration - TICK_WINDOW_EPS) / tick_sec))
	count = clampi(count, 1, 100000)
	for i in range(count):
		var start: float = start_sec + float(i) * tick_sec
		var finish: float = minf(start + tick_sec, end_sec)
		out.append([start, finish])
	return out


## 按物件开始时刻筛选练习范围：五类物件统一比较各自数组的第 0 项，
## 边界闭区间；持续型物件只要开始时刻入选就整段保留。其他时间映射字段沿用原谱面。
static func filter_chart_for_practice(chart: Dictionary, start_sec: float,
		end_sec: float) -> Dictionary:
	var low := minf(start_sec, end_sec)
	var high := maxf(start_sec, end_sec)
	var out := chart.duplicate(false)
	var first := INF
	var last := 0.0
	var count := 0
	for key in ["taps", "holds", "regions", "forbiddens", "slides"]:
		var kept: Array = []
		var source: Variant = chart.get(key, [])
		if typeof(source) == TYPE_ARRAY:
			for entry in source:
				if typeof(entry) != TYPE_ARRAY or entry.is_empty():
					continue
				var start_time := float(entry[0])
				if not is_finite(start_time) \
						or start_time < low - PRACTICE_RANGE_EPS \
						or start_time > high + PRACTICE_RANGE_EPS:
					continue
				kept.append(entry)
				first = minf(first, start_time)
				count += 1
				match key:
					"holds":
						last = maxf(last, start_time + float(entry[3])) \
							if entry.size() > 3 else maxf(last, start_time)
					"regions", "forbiddens":
						last = maxf(last, float(entry[1])) \
							if entry.size() > 1 else maxf(last, start_time)
					_:
						last = maxf(last, start_time)
		out[key] = kept
	out["first_time"] = 0.0 if first == INF else first
	out["last_time"] = last
	out["note_count"] = count
	return out
