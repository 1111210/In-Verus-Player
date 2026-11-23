class_name LaneChangeTimeline
extends RefCounted

## 轨道数改变时间线：三条临时轨道共用同一份淡入 / 淡出事件。
##
## 事件元素为 [开始秒, 结束秒, "fade_in" / "fade_out"]，按开始时间升序。
## presence_at() 返回临时轨道的存在度 0..1：
##   0 = 完全不存在（中间四条轨道之间只剩窄缝隙）；
##   1 = 完全出现（缝隙展宽为与轨道同宽的临时轨道）；
##   0 与 1 之间表示正在淡入 / 淡出。
## 输入与物件显示都以存在度大于 TrackGeometry.TEMP_LANE_EPSILON 判定临时轨道可用。

var events: Array = []


func _init(rows: Array = []) -> void:
	setup(rows)


func setup(rows: Array) -> void:
	events = []
	for row in rows:
		if typeof(row) != TYPE_ARRAY or row.size() < 3:
			continue
		var start := float(row[0])
		var end := float(row[1])
		if not is_finite(start) or not is_finite(end) or end <= start:
			continue
		var kind := str(row[2])
		if kind != "fade_in" and kind != "fade_out":
			continue
		events.append([start, end, kind])
	events.sort_custom(func(a, b): return float(a[0]) < float(b[0]))


func first_time() -> float:
	if events.is_empty():
		return 0.0
	return float(events[0][0])


func last_time() -> float:
	if events.is_empty():
		return 0.0
	return float(events[events.size() - 1][1])


func presence_at(seconds: float) -> float:
	var presence := 0.0
	for event in events:
		var start := float(event[0])
		var end := float(event[1])
		if seconds < start:
			break
		var target := 1.0 if str(event[2]) == "fade_in" else 0.0
		if seconds < end:
			var progress := (seconds - start) / maxf(1e-9, end - start)
			return lerpf(presence, target, clampf(progress, 0.0, 1.0))
		presence = target
	return presence
