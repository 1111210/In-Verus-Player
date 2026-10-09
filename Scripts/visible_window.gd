class_name VisibleWindow
extends RefCounted

## 预先算出物件的**活跃窗口** [起, 止]：物件的"显示"与"判定"都只可能落在里面。
## 窗口之外对象直接 set_process(false) —— 正式游戏里它完全不参与逐帧循环：
## 不用算位置、不用算可见性，判定（连同延后收尾）也已经在窗口内跑完了。
##
## 持续型物件（长按 / 空域 / 禁区）的做法：
##   1. 取一组**采样时刻**：物件两端（起始 / 结束）**加上持续时间内速度组的每一次
##      速度变化点** —— 相邻采样点之间流速恒定，所以折点只可能落在这组时刻上；
##   2. 把每个采样点当成一个"单键"那样，精确解出它自己的可见区间
##      （即 z(now, s) 落在 [NOTE_SPAWN_Z, 近端阈值] 内的那些 now）；
##   3. 取这些区间的**并集**，再并入"判定本身要跑的那一段"，最后留一点余量。
## z(now, t) = NOTE_SPAWN_Z · ∫_now^t v / span_ms，对 now 是分段 affine 的
## （折点 = 速度组段起点），所以每个采样点的可见区间是精确解出来的，不是逐帧采样估计。
##
## 返回并集的**外包围**（起 = 最早可见时刻，止 = 最晚可见时刻）—— 对象只有一个
## set_process 开关，中间的空隙照样会处理，代价只是空隙里多跑几帧。
## 运行时的可见性判定仍然精确（见 GameMain.z_range_of_samples 与 arc_note / hold_note），
## 活跃窗口只负责"什么时候需要参与游戏循环"。

# 空区间哨兵（x > y）
const EMPTY := Vector2(1.0, 0.0)
# 判定本身需要的余量：单键 ±0.3s、滑键窗口翻倍、长按收尾 0.2s，取 0.7s 覆盖
const JUDGE_PAD := 0.7
# 唤醒/收尾的额外余量。除了错开一帧，还要覆盖"可见的那一小段正好落在两个采样点之间"
# （此时两个采样点都在画面外、而中间那段飘带扫过画面）—— 0.5s 足够宽松。
const PAD := 0.5


## head_sec/tail_sec：物件两端的判定时刻（单键/滑键两端相同）。
## 返回 Vector2(active_from, active_to)。
static func compute(game, group, head_sec: float, tail_sec: float, plane_y: float) -> Vector2:
	var span: float = maxf(1.0, float(game.scroll_span_ms))
	var spawn_z: float = float(game.NOTE_SPAWN_Z)
	# 近端阈值留足余量：窗口尺寸变化时 near_clip 会跟着变，宁可把窗口放宽一点
	var near_z: float = float(game.near_clip_z(plane_y)) * 1.5 + 0.2
	var lo_time: float = minf(head_sec, tail_sec)
	var hi_time: float = maxf(head_sec, tail_sec)

	# 搜索范围 = 整首歌：反向流速下物件可能在离自己判定时刻很远的地方就可见
	var search_lo: float = minf(lo_time, float(game.song_start_time())) - 1.0
	var search_hi: float = maxf(float(game.chart_end_time()), hi_time + JUDGE_PAD)

	# now 轴上的折点：速度组段起点 + 物件自己的时刻 + 搜索上下界
	var cuts := PackedFloat64Array()
	cuts.append(search_lo)
	if group != null:
		for cut in group.segment_starts_between(search_lo, search_hi):
			cuts.append(cut)
	cuts.append(lo_time)
	cuts.append(hi_time)
	cuts.append(search_hi)
	cuts.sort()

	# 采样时刻：两端 + 持续时间内每一次速度变化
	var samples := PackedFloat64Array()
	samples.append(head_sec)
	samples.append(tail_sec)
	if group != null:
		for cut in group.segment_starts_between(lo_time, hi_time):
			samples.append(cut)

	# 每个采样点各自的可见区间，取并集（内层再并入判定要跑的那一段）
	var visible_from: float = INF
	var visible_to: float = -INF
	for s in samples:
		var point_window := _point_window(span, spawn_z, near_z, group, s, cuts)
		if point_window.x > point_window.y:
			continue
		visible_from = minf(visible_from, point_window.x)
		visible_to = maxf(visible_to, point_window.y)

	# 窗口必须同时覆盖"判定要跑"的那一段
	var from: float = lo_time - JUDGE_PAD
	var to: float = hi_time + JUDGE_PAD
	if visible_from != INF:
		from = minf(from, visible_from)
		to = maxf(to, visible_to)
	from = maxf(from - PAD, search_lo)
	to = minf(to + PAD, search_hi)
	return Vector2(from, to)


## 单个采样时刻 s 的可见区间：now 落在哪些小段里时 z(now, s) 落在 [spawn, near] 内。
## 小段内 z 对 now 是 affine 的，所以逐段解两个线性不等式即可（精确，无采样误差）。
static func _point_window(span: float, spawn_z: float, near_z: float, group,
		s: float, cuts: PackedFloat64Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for i in range(cuts.size() - 1):
		var u: float = cuts[i]
		var v: float = cuts[i + 1]
		if v - u < 1e-9:
			continue
		var z_u := _z(span, spawn_z, group, u, s)
		var z_v := _z(span, spawn_z, group, v, s)
		var far := _below(u, v, z_u, z_v, spawn_z)      # z 比轨道远端还远的时段
		var near := _above(u, v, z_u, z_v, near_z)      # 越过画面下边界的时段
		for piece in _subtract(_subtract([Vector2(u, v)], far), near):
			lo = minf(lo, piece.x)
			hi = maxf(hi, piece.y)
	return Vector2(lo, hi) if lo <= hi else EMPTY


## 以 now 为参考时刻、判定时刻 t 的物件位置 z。
## 用速度组的积分（cumulative）算，跨流速段也是精确值；
## 对 now 来说每个小段里 cumulative(now) 是 affine 的，所以 z 也是 affine 的。
static func _z(span: float, spawn_z: float, group, now: float, t: float) -> float:
	var integral: float = (t - now) if group == null else float(group.distance(now, t))
	return spawn_z * integral * 1000.0 / span


## [u, v] 内 z < thr 的时刻区间（z 在段内 affine）；空区间返回 EMPTY
static func _below(u: float, v: float, z_u: float, z_v: float, thr: float) -> Vector2:
	if z_u < thr and z_v < thr:
		return Vector2(u, v)
	if z_u >= thr and z_v >= thr:
		return EMPTY
	var t: float = u + (v - u) * (thr - z_u) / (z_v - z_u)
	if z_u < thr:
		return Vector2(u, t)
	return Vector2(t, v)


## [u, v] 内 z > thr 的时刻区间；空区间返回 EMPTY
static func _above(u: float, v: float, z_u: float, z_v: float, thr: float) -> Vector2:
	if z_u > thr and z_v > thr:
		return Vector2(u, v)
	if z_u <= thr and z_v <= thr:
		return EMPTY
	var t: float = u + (v - u) * (thr - z_u) / (z_v - z_u)
	if z_u > thr:
		return Vector2(u, t)
	return Vector2(t, v)


static func _intersect(a: Vector2, b: Vector2) -> Vector2:
	if a.x > a.y or b.x > b.y:
		return EMPTY
	var lo: float = maxf(a.x, b.x)
	var hi: float = minf(a.y, b.y)
	return Vector2(lo, hi) if lo <= hi else EMPTY


## [u, v] 扣掉 cut（一个区间），返回剩下的区间列表（0~2 段）
static func _subtract(pieces: Array, cut: Vector2) -> Array:
	if cut.x > cut.y:
		return pieces
	var out: Array = []
	for piece in pieces:
		if piece.x > piece.y:
			continue
		if cut.y <= piece.x + 1e-9 or cut.x >= piece.y - 1e-9:
			out.append(piece)                       # 不相交
			continue
		if cut.x > piece.x + 1e-9:
			out.append(Vector2(piece.x, cut.x))
		if cut.y < piece.y - 1e-9:
			out.append(Vector2(cut.y, piece.y))
	return out
