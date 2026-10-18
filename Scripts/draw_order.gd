class_name DrawOrder
extends RefCounted

## 地面长按在同一图层、同一轨道跨度内的持续时间排序。
##
## Godot 的 render_priority 只有 -128..127，放不下任意数量的持续时间档位。
## 因此主图层与轨道跨度继续由材质 render_priority 决定，这里提供小于一个
## 优先级档位的 y 偏移，仅用于同优先级的透明长按之间做时间排序。
const DURATION_Y_RANGE := 0.00008
const DURATION_EPSILON := 1e-6


## 返回 (持续时间名次, 最大名次)。持续时间越长名次越小、越靠下；
## 名次只在相同轨道跨度的长按之间比较。
static func hold_duration_order(chart_info: Dictionary, lane_span: int,
		duration: float) -> Vector2i:
	var durations: Array[float] = []
	var raw_holds: Variant = chart_info.get("holds", [])
	if typeof(raw_holds) != TYPE_ARRAY:
		return Vector2i.ZERO
	for entry in raw_holds:
		if typeof(entry) != TYPE_ARRAY or entry.size() < 3:
			continue
		var start_lane := int(entry[1])
		var end_lane := start_lane
		var hold_duration := 0.0
		if entry.size() >= 5:
			end_lane = int(entry[2])
			hold_duration = float(entry[3])
		else:
			hold_duration = float(entry[2])
		if absi(end_lane - start_lane) + 1 != lane_span:
			continue
		var unique := true
		for existing in durations:
			if absf(existing - hold_duration) <= DURATION_EPSILON:
				unique = false
				break
		if unique:
			durations.append(hold_duration)
	if durations.is_empty():
		return Vector2i.ZERO
	durations.sort_custom(func(a: float, b: float) -> bool: return a > b)
	for index in durations.size():
		if absf(durations[index] - duration) <= DURATION_EPSILON:
			return Vector2i(index, durations.size() - 1)
	return Vector2i(0, durations.size() - 1)


## 持续时间越短，名次越大，y 越高（更靠近摄像机），绘制时越靠上层。
static func hold_duration_y_offset(order: Vector2i) -> float:
	if order.y <= 0:
		return 0.0
	var ratio := float(order.x) / float(order.y)
	return DURATION_Y_RANGE * clampf(ratio, 0.0, 1.0)
