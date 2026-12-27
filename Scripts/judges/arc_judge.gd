class_name ArcJudge
extends RefCounted

## 空域 / 禁区单个物件的几何与 tick 记录。类别级的脱离时长、罚时和结算由
## SkyDetachJudge 统一推进；本类只保存该物件的判定带、tick 时间窗和各 tick 的
## 观测值，不持有自己的倒计时或连段状态。
##
## tick 由 GameMain.sky_tick_windows() 按开头时刻拍长的半拍逐段切出，末尾不足
## 半拍也单独成为一个 tick。每个 tick 只记录：
##   * tick_seen：窗口内所属物件的瞬时合法 bool 是否曾为 true；
##   * tick_max：窗口内观测到的脱离时长最大值，罚时期间为 200ms。
## 判定只有 Exact+ 与 Break 两档。
##
## 判定带沿用原有定义：空域比画面飘带向外扩 0.02（归一化），禁区向内缩 0.02。

var start_time: float = 0.0
var end_time: float = 0.0
## [ [时间, 左边界, 右边界, 插值], ... ]（世界坐标）
var key_points: Array = []
## 判定带余量的方向：+1 = 空域（外扩）、-1 = 禁区（内缩）
var band_margin_sign: float = 1.0
## 归一化余量换算出的世界坐标长度
var band_margin: float = 0.0

## tick 观测窗口（绝对歌曲秒，左闭右开）；末尾不足半拍也单独成段。
var tick_starts: PackedFloat64Array = PackedFloat64Array()
var tick_ends: PackedFloat64Array = PackedFloat64Array()
## 窗口内是否见过所属物件的合法状态、观测到的最大脱离时长、窗口是否已经结束。
var tick_seen: PackedByteArray = PackedByteArray()
var tick_max: PackedFloat64Array = PackedFloat64Array()
var tick_closed: PackedByteArray = PackedByteArray()
## 与 tick 等长：空字符串表示还没落定。
var verdicts: Array = []
var judged_count: int = 0

## 已经落定、还没有被物件脚本取走的判定：[ [下标, 档位], ... ]
var _new_verdicts: Array = []


## windows 为 GameMain.sky_tick_windows() 返回的 [开始秒, 结束秒] 数组。
func setup(windows: Array, start_sec: float, end_sec: float, points: Array,
		margin_world: float = 0.0, margin_sign: float = 1.0) -> void:
	tick_starts = PackedFloat64Array()
	tick_ends = PackedFloat64Array()
	for item in windows:
		tick_starts.append(float(item[0]))
		tick_ends.append(float(item[1]))
	var count := tick_ends.size()
	tick_seen = PackedByteArray()
	tick_seen.resize(count)
	tick_seen.fill(0)
	tick_max = PackedFloat64Array()
	tick_max.resize(count)
	tick_max.fill(0.0)
	tick_closed = PackedByteArray()
	tick_closed.resize(count)
	tick_closed.fill(0)
	verdicts = []
	verdicts.resize(count)
	verdicts.fill("")
	judged_count = 0
	_new_verdicts = []
	start_time = start_sec
	end_time = maxf(end_sec, start_sec)
	key_points = points
	band_margin = margin_world
	band_margin_sign = margin_sign


func judgement_point_count() -> int:
	return tick_ends.size()


func is_finished() -> bool:
	return judged_count >= tick_ends.size()


## 由 SkyDetachJudge 在落定时调用。
func settle_tick(index: int, verdict: String) -> void:
	if verdicts[index] != "":
		return
	verdicts[index] = verdict
	judged_count += 1
	_new_verdicts.append([index, verdict])


## 物件脚本每帧取走新落定的判定，用于把结果交给计分与飘字。
func take_new_verdicts() -> Array:
	var out := _new_verdicts
	_new_verdicts = []
	return out


## 物件结束时应由类别判定器把全部 tick 落定；这里只作最后的兜底。
func force_break_unjudged() -> void:
	for i in range(verdicts.size()):
		if verdicts[i] == "":
			tick_closed[i] = 1
			settle_tick(i, "Break")


# ------------------------------------------------------------------ 判定带
## 画面上的飘带边界（关键点之间线性插值；区间外按最近端点钳制）
func boundaries_at(time: float) -> Vector2:
	var t := clampf(time, start_time, end_time)
	if key_points.is_empty():
		return Vector2.ZERO
	if key_points.size() == 1 or t <= float(key_points[0][0]):
		return Vector2(float(key_points[0][1]), float(key_points[0][2]))
	for i in range(key_points.size() - 1):
		var p1 = key_points[i]
		var p2 = key_points[i + 1]
		if t >= float(p1[0]) and t <= float(p2[0]):
			var k := inverse_lerp(float(p1[0]), float(p2[0]), t)
			return Vector2(lerpf(float(p1[1]), float(p2[1]), k), lerpf(float(p1[2]), float(p2[2]), k))
	var last = key_points[key_points.size() - 1]
	return Vector2(float(last[1]), float(last[2]))


## 判定带：空域 = 飘带 ± 0.02（外扩，更好打）；禁区 = 中心不动、向内缩 0.02
func judge_band(time: float) -> Vector2:
	var bounds := boundaries_at(time)
	var margin := band_margin * band_margin_sign
	if margin >= 0.0:
		return Vector2(bounds.x - margin, bounds.y + margin)
	# 禁区：向内缩（窄于两倍余量时收成一条线，不会反向）
	var center := (bounds.x + bounds.y) * 0.5
	var half: float = maxf(0.0, (bounds.y - bounds.x) * 0.5 + margin)
	return Vector2(center - half, center + half)


## 鼠标此刻是否落在判定带内
func is_inside(cursor_x: float, time: float) -> bool:
	var bounds := judge_band(time)
	return cursor_x >= bounds.x and cursor_x <= bounds.y


## 该物件的瞬时合法位置：空域 = 鼠标在判定带内；禁区取反（见 ForbiddenJudge）
func legal_state(inside: bool) -> bool:
	return inside


## 画面上要不要给“危险”配色：空域 = 不在带内，禁区 = 停在带内
func danger_state(inside: bool) -> bool:
	return not inside
