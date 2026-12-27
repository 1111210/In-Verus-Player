class_name TimingMap
extends RefCounted

## BPM / 小节模型 —— 与编辑器 model/timing.py 的小节规则一致：
##
## * 每条记录形如 [生效时刻(秒), BPM, 每小节拍数]；
## * **每逢 BPM 变更一定新开一小节**：变更点本身就是小节线，上一段末尾的
##  不完整小节按一整节计；
## * 每小节拍数填 0 表示该段**关闭小节线**
## * 段起点已经是歌曲秒：谱面的 audio offset 由 ChartLoader 折算进去；
## * 负时刻的 BPM 定义只参与确定 0 时刻生效的 BPM 与每小节拍数，
##   更早的定义全部丢弃，0 秒之前按初始值处理；没有负时刻定义时第一段
##   保留自己的起点，否则挪动它会让小节线整体偏离物件
##
##
## 播放器的时间轴是秒，所以这里直接以秒为基准。

const INF := 1e30

# [[start_sec, bpm, beats_per_bar], ...]，按 start_sec 升序，起点含谱面 audio offset
var segments: Array = []

# 每段起点对应的**累计拍数**
var _start_beats: PackedFloat64Array = PackedFloat64Array()


func _init(initial: Array = []) -> void:
	set_segments(initial)


## 规整 BPM 分段：排序 -> 同一时刻保留最后一条 -> 丢弃 0 时刻之前的定义，
## 并把 0 时刻生效的那一段作为初始值。所有定义都在 0 之后时保留原起点，
## 以维持音频偏移下的小节线位置。
static func normalized_segments(raw: Array) -> Array:
	var cleaned: Array = []
	var order := 0
	for item in raw:
		if item is Array and item.size() >= 2:
			cleaned.append([float(item[0]), maxf(1e-6, float(item[1])),
				int(item[2]) if item.size() > 2 else 4, order])
		elif item is Dictionary:
			cleaned.append([
				float(item.get("start_sec", item.get("start_beat", 0.0))),
				maxf(1e-6, float(item.get("bpm", 120.0))),
				int(item.get("beats_per_bar", 4)),
				order,
			])
		else:
			continue
		order += 1
	if cleaned.is_empty():
		cleaned = [[0.0, 120.0, 4, 0]]
	cleaned.sort_custom(func(a, b):
		if float(a[0]) == float(b[0]):
			return int(a[3]) < int(b[3])
		return float(a[0]) < float(b[0]))
	var unique: Array = []
	for seg in cleaned:
		var entry: Array = [float(seg[0]), maxf(1e-6, float(seg[1])), int(seg[2])]
		if not unique.is_empty() and absf(float(unique[-1][0]) - float(entry[0])) < 1e-9:
			unique[-1] = entry
		else:
			unique.append(entry)
	var has_negative := false
	for seg in unique:
		if float(seg[0]) < -1e-9:
			has_negative = true
			break
	if not has_negative:
		return unique
	var base := 0
	for i in unique.size():
		if float(unique[i][0]) <= 1e-9:
			base = i
		else:
			break
	var out: Array = [[0.0, float(unique[base][1]), int(unique[base][2])]]
	for i in range(base + 1, unique.size()):
		if float(unique[i][0]) > 1e-9:
			out.append(unique[i])
	return out


func set_segments(raw: Array) -> void:
	segments = normalized_segments(raw)
	_rebuild_caches()


func _rebuild_caches() -> void:
	_start_beats = PackedFloat64Array()
	var beats := 0.0
	for i in segments.size():
		if i > 0:
			var span_sec := float(segments[i][0]) - float(segments[i - 1][0])
			beats += span_sec * float(segments[i - 1][1]) / 60.0
		_start_beats.append(beats)


func segment_index_at(t: float) -> int:
	var best := 0
	for i in segments.size():
		if float(segments[i][0]) <= t + 1e-12:
			best = i
		else:
			break
	return best


func segment_end(index: int) -> float:
	if index + 1 < segments.size():
		return float(segments[index + 1][0])
	return INF


func bpm_at(t: float) -> float:
	return float(segments[segment_index_at(t)][1])


func beats_per_bar_at(t: float) -> int:
	return int(segments[segment_index_at(t)][2])


func seconds_per_beat(t: float) -> float:
	return 60.0 / bpm_at(t)


## 拍号 -> 歌曲秒
func beat_to_seconds(beat: float) -> float:
	beat = float(beat)
	var index := 0
	for i in _start_beats.size():
		if _start_beats[i] <= beat + 1e-12:
			index = i
		else:
			break
	return float(segments[index][0]) + (beat - _start_beats[index]) * 60.0 / float(segments[index][1])


## 歌曲秒 -> 拍号
func seconds_to_beat(t: float) -> float:
	t = float(t)
	var index := segment_index_at(t)
	return _start_beats[index] + (t - float(segments[index][0])) * float(segments[index][1]) / 60.0


## [from_sec, to_sec] 内的小节线时刻，按升序、已去重。
func bar_lines_between(from_sec: float, to_sec: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if to_sec < from_sec:
		return out
	for i in segments.size():
		var seg_start := float(segments[i][0])
		if seg_start > to_sec + 1e-9:
			break
		var seg_end := segment_end(i)
		if seg_end < from_sec - 1e-9:
			continue
		if seg_start >= from_sec - 1e-9:
			out.append(seg_start)            # 段起点一定是小节线
		var beats_per_bar := int(segments[i][2])
		if beats_per_bar <= 0:
			continue                          # 段内关闭小节线
		var step := float(beats_per_bar) * 60.0 / float(segments[i][1])
		if step <= 1e-9:
			continue
		var t := seg_start + step
		var guard := 0
		while t <= to_sec + 1e-9 and t < seg_end - 1e-9:
			if t >= from_sec - 1e-9:
				out.append(t)
			t += step
			guard += 1
			if guard > 100000:
				break                      # 安全阀：BPM 异常时不至于卡死
	return out


func bar_start_at_or_before(t: float) -> float:
	var index := segment_index_at(t)
	var seg_start := float(segments[index][0])
	var beats_per_bar := int(segments[index][2])
	if beats_per_bar <= 0:
		return seg_start
	var step := float(beats_per_bar) * 60.0 / float(segments[index][1])
	if step <= 1e-9:
		return seg_start
	var count := floori((t - seg_start) / step + 1e-9)
	return seg_start + maxi(0, count) * step


func describe() -> String:
	var parts := PackedStringArray()
	for seg in segments:
		parts.append("%.3fs %.1fBPM %d/4" % [float(seg[0]), float(seg[1]), int(seg[2])])
	return "TimingMap[%s]" % ", ".join(parts)
