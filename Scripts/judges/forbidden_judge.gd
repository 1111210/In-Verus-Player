class_name ForbiddenJudge
extends ArcJudge

## 禁区判定器：规则与空域**完全一致**
## 只有"保持"的含义取反 ——
##  * 空域：鼠标**在区域内** = 保持；
##  * 禁区：鼠标**在区域外** = 保持，停在区域内算"离开"。
## 因此玩家必须躲开这条飘带；配色也跟着取反。


func held_state(inside: bool) -> bool:
	return not inside


func danger_state(inside: bool) -> bool:
	return inside
