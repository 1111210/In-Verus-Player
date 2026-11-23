class_name DrawOrder
extends RefCounted

## 绘制顺序：图层与轨道跨度决定材质 render_priority，持续时间决定同优先级
## 长按之间的 y 偏移。物件的摆放与判定不受这里影响。
##
## 图层顺序与编辑器 In Verus 的 model/notes.py 基本一致，只有空域与禁区被拆成
## 两层：两者可以在同一位置重叠，分成两层后各自的半透明颜色按固定顺序叠加，
## 不会因为排序抖动互相盖住。滑键仍在最上层。
##
## Godot 的 render_priority 只有 -128..127，放不下任意数量的持续时间档位，
## 因此同图层、同跨度内再用小于一个优先级档位的 y 偏移区分持续时间。

# 图层：自下而上为多轨长按、单轨长按、多轨单键、单轨单键、空域、禁区、滑键
const LAYER_MULTI_HOLD := 0
const LAYER_SINGLE_HOLD := 1
const LAYER_MULTI_TAP := 2
const LAYER_SINGLE_TAP := 3
const LAYER_REGION := 4
const LAYER_FORBIDDEN := 5
const LAYER_SLIDE := 6
# 同层内跨的轨道越多越先画，最宽跨 9 条显示轨道；区间物件取 0 跨度，
# 因此每个图层要预留 10 个优先级取值，相邻图层才不会撞在一起。
const LANE_SPAN_MAX := 9
const LAYER_PRIORITY_STRIDE := 10

const DURATION_Y_RANGE := 0.00008
const DURATION_EPSILON := 1e-6


## 材质 render_priority：图层越高数值越大，同层里跨度越大数值越小。
static func layer_priority(layer: int, lane_span: int = 0) -> int:
	var span_term := LANE_SPAN_MAX
	if lane_span > 0:
		span_term = LANE_SPAN_MAX - clampi(lane_span, 1, LANE_SPAN_MAX)
	return layer * LAYER_PRIORITY_STRIDE + span_term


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
	var start_lane := float(entry[1])
	var end_lane := start_lane
	var duration := 0.0
	if entry.size() >= 5:
		end_lane = float(entry[2])
		duration = float(entry[3])
	else:
		duration = float(entry[2])
	return Vector2(float(TrackGeometry.display_span_count(start_lane, end_lane)), duration)


static func _duration_key(duration: float) -> int:
	return int(round(duration / DURATION_EPSILON))


## 持续时间越短，名次越大，y 越高（更靠近摄像机），绘制时越靠上层。
static func hold_duration_y_offset(order: Vector2i) -> float:
	if order.y <= 0:
		return 0.0
	var ratio := float(order.x) / float(order.y)
	return DURATION_Y_RANGE * clampf(ratio, 0.0, 1.0)
