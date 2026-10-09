class_name VisibleWindow
extends RefCounted

## 预先算出物件的**活跃窗口** [起, 止]：物件的"显示"与"判定"都只可能落在里面。
## 窗口之外对象直接 set_process(false) —— 正式游戏里它完全不参与逐帧循环：
## 不用算位置、不用算可见性，判定（连同延后收尾）也已经在窗口内跑完了。
##
## 可见判据与 GameMain.in_view 完全一致：
##     max(z_a, z_b) ≥ NOTE_SPAWN_Z  且  min(z_a, z_b) ≤ near_clip
## 其中 z(now, t) = NOTE_SPAWN_Z · ∫_now^t v / span_ms。
##
## 对 now 来说 v 是**分段常量**（折点 = 速度组段起点、以及物件自己的时刻），
## 所以每个小段上 z 都是 affine 的："两者都太远"和"两者都太近"的时刻集合各自是区间，
## 可见集合可以**精确解出来**（不是按帧采样估计，也不会漏掉很短的一段），
## 反向流速下物件来回进出画面（可见区间不止一段）也同样正确 —— 这里把它们并成一段。

# 空区间哨兵（x > y）
const EMPTY := Vector2(1.0, 0.0)
# 判定本身需要的余量：单键 ±0.3s、滑键窗口翻倍、长按收尾 0.2s，取 0.7s 覆盖
const JUDGE_PAD := 0.7
# 唤醒/收尾的额外余量（错开一帧也不会漏）
const PAD := 0.25


## head_sec/tail_sec：物件两端的判定时刻（单键/滑键两端相同）。
## clamp_head = true：近端用 max(now, head)（空域/禁区"已经过去的部分不显示"那套）。
## 返回 Vector2(active_from, active_to)。
static func compute(game, group, head_sec: float, tail_sec: float,
		clamp_head: bool, plane_y: float) -> Vector2:
	var span: float = maxf(1.0, float(game.scroll_span_ms))
	var spawn_z: float = float(game.NOTE_SPAWN_Z)
	# 近端阈值留足余量：窗口尺寸变化时 near_clip 会跟着变，宁可把窗口放宽一点
	var near_z: float = float(game.near_clip_z(plane_y)) * 1.5 + 0.2
	var lo_time: float = minf(head_sec, tail_sec)
	var hi_time: float = maxf(head_sec, tail_sec)

	# 搜索范围 = 整首歌：反向流速下物件可能在离自己判定时刻很远的地方就可见
	var search_lo: float = minf(lo_time, float(game.song_start_time())) - 1.0
	var search_hi: float = maxf(float(game.chart_end_time()), hi_time + JUDGE_PAD)

	# 折点：速度组段起点 + 物件自己的时刻 + 上下界
	var cuts := PackedFloat64Array()
	cuts.append(search_lo)
	if group != null:
		for cut in group.segment_starts_between(search_lo, search_hi):
			cuts.append(cut)
	cuts.append(lo_time)
	cuts.append(hi_time)
	cuts.append(search_hi)
	cuts.sort()

	var visible_from: float = INF
	var visible_to: float = -INF
	for i in range(cuts.size() - 1):
		var u: float = cuts[i]
		var v: float = cuts[i + 1]
		if v - u < 1e-9:
			continue
		# 这一段 now ∈ [u, v] 上要检查的采样时刻：近端锚点 + 远端 + 中间的流速折点。
		# 反向流速时**中段折点**可能是整条物件里唯一可见的部分，只看两端会漏掉。
		var anchors := _anchor_times(u, v, head_sec, tail_sec, clamp_head, group)
		# "所有采样点都太远"（z 比轨道远端还远）与"都太近"（越过画面下边界）
		# 各自是若干区间的交集；从 [u, v] 里扣掉这两段就是可见的那一段。
		var far := Vector2(u, v)
		var near := Vector2(u, v)
		for t in anchors:
			var z_u := _z(span, spawn_z, group, u, t)
			var z_v := _z(span, spawn_z, group, v, t)
			far = _intersect(far, _below(u, v, z_u, z_v, spawn_z))
			near = _intersect(near, _above(u, v, z_u, z_v, near_z))
		# 可见 = [u, v] 扣掉这两段
		var visible := _subtract(_subtract([Vector2(u, v)], far), near)
		for piece in visible:
			visible_from = minf(visible_from, piece.x)
			visible_to = maxf(visible_to, piece.y)

	# 窗口必须同时覆盖"判定要跑"的那一段
	var from: float = lo_time - JUDGE_PAD
	var to: float = hi_time + JUDGE_PAD
	if visible_from != INF:
		from = minf(from, visible_from)
		to = maxf(to, visible_to)
	from = maxf(from - PAD, search_lo)
	to = minf(to + PAD, search_hi)
	return Vector2(from, to)


## 在 now ∈ [u, v] 这一段上、物件**可能画出来**的采样时刻：
## 近端锚点（空域/禁区是 max(now, start)，长按是 head）+ 远端 tail + 中间的流速段起点。
## [u, v] 内不含流速段起点，所以这一组采样在整个小段里是固定的。
static func _anchor_times(u: float, v: float, head_sec: float, tail_sec: float,
		clamp_head: bool, group) -> PackedFloat64Array:
	var a: float = head_sec
	if clamp_head:
		a = maxf(v, head_sec)
	var out := PackedFloat64Array()
	out.append(a)
	out.append(tail_sec)
	if group != null:
		for cut in group.segment_starts_between(a, tail_sec):
			out.append(cut)
	return out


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
