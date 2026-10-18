class_name DrawOrder
extends RefCounted

## 地面长按在同一图层、同一轨道跨度内的持续时间排序。
##
## Godot 的 render_priority 只有 -128..127，放不下任意数量的持续时间档位。
## 因此主图层与轨道跨度继续由材质 render_priority 决定，这里提供小于一个
## 优先级档位的 y 偏移，仅用于同优先级的透明长按之间做时间排序。
const DURATION_Y_RANGE := 0.00008
const DURATION_EPSILON := 1e-6


## 一次性为全部长按生成 (持续时间名次, 最大名次)，返回顺序与 holds 一致。
## 名次只在相同轨道跨度的长按之间比较。
static func build_hold_duration_orders(holds: Array) -> Array:
	var unique_by_span: Dictionary = {}
	var metadata: Array = []
	for entry in holds:
		var metrics := _hold_metrics(entry)
		if metrics.x < 0.0:
			metadata.append({})
			continue
		var lane_span := int(metrics.x)
		var duration := metrics.y
		var duration_key := _duration_key(duration)
		if not unique_by_span.has(lane_span):
			unique_by_span[lane_span] = {}
		var durations: Dictionary = unique_by_span[lane_span]
		durations[duration_key] = duration
		metadata.append({"span": lane_span, "key": duration_key})

	var order_by_span: Dictionary = {}
	for lane_span in unique_by_span:
		var durations: Dictionary = unique_by_span[lane_span]
		var keys := durations.keys()
		keys.sort_custom(func(a, b): return float(durations[a]) > float(durations[b]))
		var indexes: Dictionary = {}
		for index in keys.size():
			indexes[keys[index]] = index
		order_by_span[lane_span] = {"indexes": indexes, "last": keys.size() - 1}

	var orders: Array = []
	for meta in metadata:
		if meta.is_empty():
			orders.append(Vector2i.ZERO)
			continue
		var data: Dictionary = order_by_span[int(meta["span"])]
		var indexes: Dictionary = data["indexes"]
		orders.append(Vector2i(int(indexes[int(meta["key"])]), int(data["last"])))
	return orders


static func _hold_metrics(entry) -> Vector2:
	if typeof(entry) != TYPE_ARRAY or entry.size() < 3:
		return Vector2(-1.0, 0.0)
	var start_lane := int(entry[1])
	var end_lane := start_lane
	var duration := 0.0
	if entry.size() >= 5:
		end_lane = int(entry[2])
		duration = float(entry[3])
	else:
		duration = float(entry[2])
	return Vector2(absi(end_lane - start_lane) + 1, duration)


static func _duration_key(duration: float) -> int:
	return int(round(duration / DURATION_EPSILON))


## 持续时间越短，名次越大，y 越高（更靠近摄像机），绘制时越靠上层。
static func hold_duration_y_offset(order: Vector2i) -> float:
	if order.y <= 0:
		return 0.0
	var ratio := float(order.x) / float(order.y)
	return DURATION_Y_RANGE * clampf(ratio, 0.0, 1.0)
