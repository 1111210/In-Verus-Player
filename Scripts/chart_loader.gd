class_name ChartLoader
extends RefCounted

## 谱面加载：把**编辑器导出的 JSON** 转成播放器内部使用的数组格式。
##
## 两边的差异与换算：
##  * 编辑器以「拍」为时间轴，并带一个音频偏移 ``timing.offset_ms``；
##  播放器的物件数据以「秒」为时间轴 —— 这里用 BPM 表把拍换算成秒再加上偏移。
##  * 速度组的段点同样按拍记录，倍率语义两边一致，所以只换算时间。
##  * 编辑器的鼠标横坐标是 0..1 归一化，参照「合法区域」；
##  播放器这边把合法区对齐到**鼠标可达范围**
## 按这个区间线性映射。
##  * 空域/禁区的边界是「起点→终点 + 缓动」，播放器的飘带用折线关键点，
##  所以按固定点数采样，保留缓入/缓出的形状。
##  * 轨道物件的 lane_start / lane_end 保留编辑器的轨道编号：整数为常驻轨道，
##  1.5 / 2.5 / 3.5 为中间三条临时轨道。轨道数改变事件同样从拍换算成秒。
##  * 编辑器的 timing.offset_ms 是音频流内的偏移，直接算进物件时间；
##  倍速播放时它在音频源时间上不变，真实耗时自然按倍速缩短。

const EASE_LINEAR := "linear"
const EASE_IN := "ease_in"
const EASE_OUT := "ease_out"

# 编辑器合法区对应的播放器世界坐标范围 = 鼠标可达范围。
# GameMain 会用 TrackGeometry 的天空合法区覆盖这两个值，保证两边永远一致。
var sky_left: float = -3.325
var sky_right: float = 3.325
# 空域/禁区边界的采样点数
const REGION_SAMPLES := 9
# 滑键的最小跨度：只在谱面的起止位置重合时补上，数值与编辑器的 MIN_SLIDE_SPAN 一致。
# 有明确跨度的滑键一律按谱面原值使用；把它撑宽会让首尾相接的窄滑键互相重叠。
const SLIDE_MIN_SPAN := 0.06

var last_error: String = ""


## 指定鼠标可达范围
func set_sky_range(left_x: float, right_x: float) -> void:
	sky_left = minf(left_x, right_x)
	sky_right = maxf(left_x, right_x)


## 读取并解析谱面文件；失败返回空字典并把原因写进 last_error
func load_file(path: String) -> Dictionary:
	last_error = ""
	if not FileAccess.file_exists(path):
		last_error = "文件不存在：%s" % path
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		last_error = "文件为空或无法读取：%s" % path
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		last_error = "JSON 根节点必须是对象"
		return {}
	return parse(parsed, path.get_base_dir())


## 把编辑器字典转成播放器格式
func parse(data: Dictionary, base_dir: String = "") -> Dictionary:
	last_error = ""
	# 编辑器导出的物件分两个数组：lanes与 mouse；
	# 同时接受 notes 字段。
	var notes: Array = []
	for key in ["lanes", "mouse", "notes"]:
		var part: Variant = data.get(key, [])
		if typeof(part) == TYPE_ARRAY:
			notes.append_array(part)
	if notes.is_empty():
		last_error = "谱面里没有物件（lanes / mouse 都是空的）"
	var timing_data: Dictionary = data.get("timing", {})
	var converter := _TimeConverter.new()
	# 主字段为 bpm_segments，同时接受别名 segments。
	var bpm_rows: Variant = timing_data.get("bpm_segments", timing_data.get("segments", []))
	converter.setup(bpm_rows, float(timing_data.get("offset_ms", 0.0)))
	if converter.broken:
		last_error = "timing.segments 格式错误"
		return {}

	var out := {
		"format": str(data.get("format", "")),
		"version": int(data.get("version", 0)),
		"metadata": data.get("metadata", {}),
		"timing": converter.timing_rows(),
		"speed_groups": _speed_groups(data.get("speed_groups", []), converter),
		"taps": [],
		"holds": [],
		"regions": [],
		"forbiddens": [],
		"slides": [],
		"audio_path": _resolve_audio(data.get("metadata", {}), base_dir),
	}
	out["lane_changes"] = _lane_changes(data.get("lane_changes", {}), converter)
	var skipped := 0
	for raw in notes:
		if typeof(raw) != TYPE_DICTIONARY:
			skipped += 1
			continue
		var kind := str(raw.get("type", ""))
		var group := int(raw.get("group", 0))
		match kind:
			"lane":
				var lane_start: float = _lane_position(raw.get("lane_start", 0))
				var lane_end: float = _lane_position(raw.get("lane_end", lane_start))
				if lane_start > lane_end:
					var swapped := lane_start
					lane_start = lane_end
					lane_end = swapped
				var head: float = converter.beat_to_sec(float(raw.get("beat_start", 0.0)))
				var tail: float = converter.beat_to_sec(float(raw.get("beat_end", raw.get("beat_start", 0.0))))
				if tail - head > 1e-4:
					out["holds"].append([head, lane_start, lane_end, tail - head, group])
				else:
					out["taps"].append([head, lane_start, lane_end, group])
			"region", "forbidden":
				var region := _region(raw, converter, group)
				if region.is_empty():
					skipped += 1
				else:
					out["regions" if kind == "region" else "forbiddens"].append(region)
			"slide":
				out["slides"].append(_slide(raw, converter, group))
			_:
				skipped += 1
	if skipped > 0:
		last_error = "有 %d 个物件无法识别，已跳过" % skipped

	# 排序：按判定时刻升序，方便阅读与后续按序生成
	for key in ["taps", "holds", "regions", "forbiddens", "slides"]:
		var list: Array = out[key]
		list.sort_custom(func(a, b): return float(a[0]) < float(b[0]))

	out["first_time"] = _first_time(out)
	out["last_time"] = _last_time(out)
	out["note_count"] = out["taps"].size() + out["holds"].size() + out["regions"].size() \
		+ out["forbiddens"].size() + out["slides"].size()
	return out


# ------------------------------------------------------------------ 内部
func _speed_groups(raw_groups: Variant, converter) -> Array:
	var out: Array = []
	if typeof(raw_groups) != TYPE_ARRAY or raw_groups.is_empty():
		return [{"id": 0, "name": "默认组", "segments": [[0.0, 1.0]]}]
	for raw in raw_groups:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var segments: Array = []
		for seg in raw.get("segments", []):
			if typeof(seg) == TYPE_DICTIONARY:
				segments.append([converter.beat_to_sec(float(seg.get("start_beat", 0.0))),
					float(seg.get("multiplier", 1.0))])
		if segments.is_empty():
			segments = [[0.0, 1.0]]
		out.append({
			"id": int(raw.get("id", 0)),
			"name": str(raw.get("name", "")),
			"segments": segments,
		})
	if out.is_empty():
		out = [{"id": 0, "name": "默认组", "segments": [[0.0, 1.0]]}]
	return out


## 轨道数改变事件：编辑器按拍记录，播放器按秒使用。
## 三条临时轨道共用同一份时间线，旧版逐轨重复的事件在这里去重。
func _lane_changes(raw: Variant, converter) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_DICTIONARY:
		return out
	var rows: Variant = raw.get("events", [])
	if typeof(rows) != TYPE_ARRAY:
		return out
	for row in rows:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var kind := str(row.get("type", ""))
		if kind != "fade_in" and kind != "fade_out":
			continue
		var start := float(row.get("start_beat", 0.0))
		var end := float(row.get("end_beat", start))
		if not is_finite(start) or not is_finite(end) or end <= start:
			continue
		out.append([
			converter.beat_to_sec(start),
			converter.beat_to_sec(end),
			kind,
		])
	out.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var unique: Array = []
	for entry in out:
		if not unique.is_empty() and _same_lane_change(unique[unique.size() - 1], entry):
			continue
		unique.append(entry)
	return unique


func _same_lane_change(a: Array, b: Array) -> bool:
	return str(a[2]) == str(b[2]) \
		and absf(float(a[0]) - float(b[0])) <= 1e-9 \
		and absf(float(a[1]) - float(b[1])) <= 1e-9


## 编辑器轨道编号：整数轨道 0..5，临时轨道 1.5 / 2.5 / 3.5。
## 读取时吸附到最近的合法位置，避免浮点误差把整数轨道落到错误位置。
func _lane_position(value: Variant) -> float:
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		return 0.0
	return TrackGeometry.nearest_lane_position(float(value))


func _region(raw: Dictionary, converter, group: int) -> Array:
	var beat_start := float(raw.get("beat_start", 0.0))
	var beat_end := float(raw.get("beat_end", beat_start))
	if absf(beat_end - beat_start) < 1e-6:
		return []
	var left: Dictionary = raw.get("left", {})
	var right: Dictionary = raw.get("right", {})
	var key_points: Array = []
	for i in REGION_SAMPLES:
		var progress := float(i) / float(REGION_SAMPLES - 1)
		var beat: float = lerpf(beat_start, beat_end, progress)
		var left_x := sky_x(_curve_value(left, progress))
		var right_x := sky_x(_curve_value(right, progress))
		key_points.append([
			converter.beat_to_sec(beat),
			minf(left_x, right_x),
			maxf(left_x, right_x),
			"linear",
		])
	return [key_points[0][0], key_points[key_points.size() - 1][0], key_points, group]


func _curve_value(curve: Dictionary, progress: float) -> float:
	var start := float(curve.get("start", 0.0))
	var end := float(curve.get("end", start))
	var p := clampf(progress, 0.0, 1.0)
	var easing := str(curve.get("ease", EASE_LINEAR))
	var k := p
	if easing == EASE_IN:
		k = p * p
	elif easing == EASE_OUT:
		k = 1.0 - (1.0 - p) * (1.0 - p)
	return start + (end - start) * k


func _slide(raw: Dictionary, converter, group: int) -> Array:
	var beat := float(raw.get("beat", 0.0))
	var x_start := float(raw.get("x_start", 0.0))
	var x_end := float(raw.get("x_end", x_start))
	var span := absf(x_end - x_start)
	if span < 1e-6:
		# 起止重合：最小跨度补在三角形较矮的一端，厚端留在谱面给出的横坐标上。
		# 退化滑键按向右处理，楔形的厚端在 +x，因此向左侧补出尾端。
		span = SLIDE_MIN_SPAN
		x_start -= span
	var center := (x_start + x_end) * 0.5
	var direction: int = 1 if x_end >= x_start else -1
	return [
		converter.beat_to_sec(beat),
		sky_x(center),
		span * (sky_right - sky_left),
		direction,
		group,
	]


## 编辑器归一化横坐标-> 播放器世界 x。
## **不做**范围限制：编辑器允许把装饰性物件摆到合法区之外，
## 那是预期行为 —— 播放器要照样画出来，截断会让宽飘带/宽滑键看起来缺一块。
func sky_x(norm_x: float) -> float:
	return sky_left + norm_x * (sky_right - sky_left)


func _resolve_audio(metadata: Dictionary, base_dir: String) -> String:
	var rel := str(metadata.get("audio_file", "")).strip_edges()
	if rel.is_empty():
		return ""
	var candidates: Array = []
	if rel.is_absolute_path():
		candidates.append(rel)
	else:
		if not base_dir.is_empty():
			candidates.append(base_dir.path_join(rel))
			candidates.append(base_dir.path_join("audio").path_join(rel.get_file()))
		candidates.append(rel)
	for path in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""


func _first_time(chart: Dictionary) -> float:
	var first := INF
	for key in ["taps", "holds", "regions", "forbiddens", "slides"]:
		for entry in chart[key]:
			first = minf(first, float(entry[0]))
	return 0.0 if first == INF else first


func _last_time(chart: Dictionary) -> float:
	var last := 0.0
	for entry in chart["taps"]:
		last = maxf(last, float(entry[0]))
	for entry in chart["holds"]:
		last = maxf(last, float(entry[0]) + float(entry[3]))
	for key in ["regions", "forbiddens"]:
		for entry in chart[key]:
			last = maxf(last, float(entry[1]))
	for entry in chart["slides"]:
		last = maxf(last, float(entry[0]))
	return last


## 拍 <-> 秒 换算
class _TimeConverter extends RefCounted:
	var _beats: PackedFloat64Array = PackedFloat64Array()   # 每段起点累计秒
	var _bpms: PackedFloat64Array = PackedFloat64Array()
	var _start_beats: PackedFloat64Array = PackedFloat64Array()
	var _bars: PackedInt32Array = PackedInt32Array()
	var offset_sec: float = 0.0
	var broken := false

	func setup(rows: Variant, offset_ms: float) -> void:
		offset_sec = offset_ms / 1000.0
		var cleaned: Array = []
		if typeof(rows) == TYPE_ARRAY:
			for row in rows:
				if typeof(row) == TYPE_DICTIONARY:
					cleaned.append([
						float(row.get("start_beat", 0.0)),
						maxf(1e-6, float(row.get("bpm", 120.0))),
						int(row.get("beats_per_bar", 4)),
					])
		if cleaned.is_empty():
			cleaned = [[0.0, 120.0, 4]]
		cleaned.sort_custom(func(a, b): return a[0] < b[0])
		if absf(float(cleaned[0][0])) > 1e-9:
			cleaned[0][0] = 0.0
		var seconds := 0.0
		for i in cleaned.size():
			if i > 0:
				seconds += (float(cleaned[i][0]) - float(cleaned[i - 1][0])) * 60.0 / float(cleaned[i - 1][1])
			_start_beats.append(float(cleaned[i][0]))
			_beats.append(seconds)
			_bpms.append(float(cleaned[i][1]))
			_bars.append(int(cleaned[i][2]))

	func beat_to_sec(beat: float) -> float:
		var index := 0
		for i in _start_beats.size():
			if _start_beats[i] <= beat + 1e-12:
				index = i
			else:
				break
		return _beats[index] + (beat - _start_beats[index]) * 60.0 / _bpms[index] + offset_sec

	## 播放器的 timing 表
	func timing_rows() -> Array:
		var out: Array = []
		for i in _start_beats.size():
			out.append([_beats[i] + offset_sec, _bpms[i], _bars[i]])
		return out
