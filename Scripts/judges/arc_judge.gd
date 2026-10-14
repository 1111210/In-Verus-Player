class_name ArcJudge
extends RefCounted

## 空域（原版 SkyArea）判定机：**每个物件一份连崩状态机**，由手指位置驱动
## （见 SkyChain；原版反编译里那套全局状态 / `_sfA` 采样可能是失真结果，不采用）。
##
## 判定点：半拍网格上的 tick，末尾离最后一个网格点 ≥2ms 才补一点
## （见 `GameMain.judgement_ticks()`）。每个判定点只有两档：
##   * 连段仍在（安全时长 > 0）-> Exact+（原版 Shiny）；
##   * 强制 Miss 期 / 音符结束时已断连 -> Break（原版 Miss）；
##   * 已断连但强制期已过 -> 判定点挂起，等回到带内复活或等音符结束一次性 Break。
##
## 判定带：空域比画面上的飘带向外扩 0.02（归一化），禁区向内缩 0.02
## （原版常量 `_VD._LEA = 0.02f`）。

var start_time: float = 0.0
var end_time: float = 0.0
## [ [时间, 左边界, 右边界, 插值], ... ]（世界坐标）
var key_points: Array = []
## 判定带余量的方向：+1 = 空域（外扩）、-1 = 禁区（内缩）
var band_margin_sign: float = 1.0
## 归一化余量换算出的世界坐标长度
var band_margin: float = 0.0

## 判定点时刻（秒，升序；空域没有"开头点击"）
var ticks: Array = []
## 与 ticks 等长："" = 还没落定
var verdicts: Array = []
var judged_count: int = 0

## 本物件自己的连崩状态机
var chain: SkyChain = SkyChain.new()


func setup(tick_times: Array, start_sec: float, end_sec: float, points: Array,
		margin_world: float = 0.0, margin_sign: float = 1.0) -> void:
	ticks = tick_times.duplicate()
	verdicts = []
	verdicts.resize(ticks.size())
	verdicts.fill("")
	judged_count = 0
	start_time = start_sec
	end_time = maxf(end_sec, start_sec)
	key_points = points
	band_margin = margin_world
	band_margin_sign = margin_sign
	chain.reset(start_time)


func judgement_point_count() -> int:
	return ticks.size()


func is_finished() -> bool:
	return judged_count >= ticks.size()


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


## "保持"状态：空域 = 鼠标停在带内；禁区取反（见 ForbiddenJudge）
func held_state(inside: bool) -> bool:
	return inside


## 画面上要不要给"危险"配色：空域 = 不在带内，禁区 = 停在带内
func danger_state(inside: bool) -> bool:
	return not inside


# ------------------------------------------------------------------ 每帧判定
## 推进到 now；返回本帧新产生的判定 [[下标, verdict], ...]
## history 里的进/出带跳变由 ArcNote 逐帧写入（只逐帧采样，不做帧内插值估计）。
func step(now: float, history: StateTimeline) -> Array:
	var out: Array = []
	# 到点的判定点逐个结算：先把状态机推进到判定点自己的时刻，再给档位
	for i in range(ticks.size()):
		if verdicts[i] != "":
			continue
		var tick_time := float(ticks[i])
		if tick_time > now + 1e-9:
			break
		chain.advance_to(tick_time, history)
		var verdict := _judge_tick(now)
		if verdict != "":
			verdicts[i] = verdict
			judged_count += 1
			out.append([i, verdict])
	# 状态机再推进到"现在"（最多推到音符结尾：区间之外的手指位置不参与成活判定）
	chain.advance_to(minf(now, end_time), history)
	return out


## 这一段结束时调用：把还挂着的判定点收尾
func finish(now: float, history: StateTimeline) -> Array:
	chain.advance_to(minf(now, end_time), history)
	var out: Array = []
	for i in range(ticks.size()):
		if verdicts[i] != "":
			continue
		var verdict := "Exact+" if (chain.alive and not chain.is_forced()) else "Break"
		verdicts[i] = verdict
		judged_count += 1
		out.append([i, verdict])
	return out


func _judge_tick(now: float) -> String:
	if chain.is_forced():
		return "Break"                          # 强制 Miss 期：一律 Break
	if not chain.alive:
		return "Break" if now > end_time + 1e-9 else ""   # 结束时仍未成活 -> Break
	return "Exact+"                             # 连段仍在 -> Exact+
