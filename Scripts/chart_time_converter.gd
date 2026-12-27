class_name ChartTimeConverter
extends RefCounted

## 编辑器谱面时间转换：把以拍为单位的 BPM 段和物件时间换算为歌曲秒。
## 第 0 拍对应音频流内的 offset 秒；负拍按 0 时刻生效的初始 BPM 向前积分，
## 更早的 BPM 定义不参与换算。结果同时作为播放器 TimingMap 的秒制分段输入。

var _times: PackedFloat64Array = PackedFloat64Array()
var _bpms: PackedFloat64Array = PackedFloat64Array()
var _start_beats: PackedFloat64Array = PackedFloat64Array()
var _bars: PackedInt32Array = PackedInt32Array()
var offset_sec: float = 0.0
var broken := false


func setup(rows: Variant, offset_ms: float) -> void:
	offset_sec = offset_ms / 1000.0
	_start_beats.clear()
	_bpms.clear()
	_bars.clear()
	_times.clear()
	var cleaned: Array = []
	var order := 0
	if typeof(rows) == TYPE_ARRAY:
		for row in rows:
			if typeof(row) == TYPE_DICTIONARY:
				var start := float(row.get("start_beat", 0.0))
				var bpm := float(row.get("bpm", 120.0))
				if not is_finite(start) or not is_finite(bpm):
					continue
				cleaned.append([
					start,
					maxf(1e-6, bpm),
					int(row.get("beats_per_bar", 4)),
					order,
				])
				order += 1
	if cleaned.is_empty():
		cleaned = [[0.0, 120.0, 4, 0]]
	cleaned.sort_custom(func(a, b):
		if float(a[0]) == float(b[0]):
			return int(a[3]) < int(b[3])
		return float(a[0]) < float(b[0]))
	var unique: Array = []
	for row in cleaned:
		if not unique.is_empty() \
				and absf(float(unique[-1][0]) - float(row[0])) < 1e-9:
			unique[-1] = row
		else:
			unique.append(row)
	# 所有 BPM 段都从 0 拍之后开始：第一段覆盖起始拍，与编辑器一致。
	if float(unique[0][0]) > 1e-9:
		unique[0][0] = 0.0
	var start_beats := PackedFloat64Array()
	var bpms := PackedFloat64Array()
	var bars := PackedInt32Array()
	for row in unique:
		start_beats.append(float(row[0]))
		bpms.append(float(row[1]))
		bars.append(int(row[2]))
	var count := start_beats.size()
	var times := PackedFloat64Array()
	times.resize(count)
	# 第 0 拍锚定在 offset 秒；负拍偏移由各段 BPM 向前积分得到。
	var anchor := 0
	for i in count:
		if start_beats[i] <= 1e-12:
			anchor = i
		else:
			break
	times[anchor] = offset_sec + start_beats[anchor] * 60.0 / bpms[anchor]
	for i in range(anchor - 1, -1, -1):
		times[i] = times[i + 1] \
			- (start_beats[i + 1] - start_beats[i]) * 60.0 / bpms[i]
	for i in range(anchor + 1, count):
		times[i] = times[i - 1] \
			+ (start_beats[i] - start_beats[i - 1]) * 60.0 / bpms[i - 1]
	# 0 时刻（歌曲秒）生效的段作为初始 BPM；更早的段全部丢弃，
	# 负拍换算与 0 秒前的恒速初始 BPM 保持一致。
	var base := 0
	for i in count:
		if times[i] <= 1e-9:
			base = i
		else:
			break
	if base > 0:
		start_beats = start_beats.slice(base)
		bpms = bpms.slice(base)
		bars = bars.slice(base)
		times = times.slice(base)
	_start_beats = start_beats
	_bpms = bpms
	_bars = bars
	_times = times


func beat_to_sec(beat: float) -> float:
	var index := 0
	for i in _start_beats.size():
		if _start_beats[i] <= beat + 1e-12:
			index = i
		else:
			break
	return _times[index] + (beat - _start_beats[index]) * 60.0 / _bpms[index]


## 播放器的 timing 表
func timing_rows() -> Array:
	var out: Array = []
	for i in _start_beats.size():
		out.append([_times[i], _bpms[i], _bars[i]])
	return TimingMap.normalized_segments(out)
