class_name ForbiddenJudge
extends ArcJudge

## 禁区判定器：规则与空域**完全一致**（见 ArcJudge：区间内保持 ≥30% 且离开总时长
## ≤200ms -> Exact+，否则 Break，没有 Near、不做延后），只有"保持"的含义取反 ——
##   * 空域：鼠标**在区域内** = 保持（安全）；
##   * 禁区：鼠标**在区域外** = 保持（安全），停在区域内算"离开"。
## 因此玩家必须躲开这条飘带；配色也跟着取反（区域内 = 危险）。


func held_state(inside: bool) -> bool:
	return not inside


func danger_state(inside: bool) -> bool:
	return inside
