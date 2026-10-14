class_name ForbiddenJudge
extends ArcJudge

## 禁区判定器：原版没有禁区，这里是"空域规则 + 判定取反"的自定义音符：
## 判定流程、连崩状态机、判定点生成与空域**完全一致**，只有两处不同 ——
##  * "保持"的含义取反：空域 = 鼠标在带内，禁区 = 鼠标在带外
##    （所以玩家必须躲开这条飘带，配色也跟着取反）；
##  * 判定用的横向带比禁区**画面上的实际大小略小**（空域是略大）：
##    空域 lo − 0.02 / hi + 0.02，禁区 lo + 0.02 / hi − 0.02。
##    见 ForbiddenNote.judge_band()。


func held_state(inside: bool) -> bool:
	return not inside


func danger_state(inside: bool) -> bool:
	return inside
