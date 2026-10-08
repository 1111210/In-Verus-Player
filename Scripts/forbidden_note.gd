# forbidden_note.gd
class_name ForbiddenNote
extends ArcNote

## 禁区：判定规则与空域**完全一致**（每半拍一个判定区间、延后判定、200ms 宽限、
## 结束立即收尾），只是把"保持"状态取反 ——
##   * 空域：鼠标**在区域外** = 离开（危险）
##   * 禁区：鼠标**在区域内** = 离开（危险），停在区域外才是保持
## 因此玩家必须"躲开"这条飘带，一直待在里面会按区间判 Break。
##
## 贴图/配色是空域的红色版本：
##   * 区域外（安全）-> 暗红半透明；
##   * 区域内（危险）-> 亮红、更不透明；
## 并且以更高的 render_priority 后画，和同位置的空域重叠时两种半透明颜色
## 正常叠加（blend_mix），不会互相闪烁或盖死。


func _ready():
	color_safe = Color(0.8, 0.13, 0.13, 0.7)      # 安全（待在区域外）
	color_danger = Color(0.8, 0.13, 0.13, 0.7)     # 危险（停在区域内）
	render_priority = 1
	super._ready()


func _held_state(inside: bool) -> bool:
	return not inside                                # 与空域相反


func _danger_state(inside: bool) -> bool:
	return inside


## 还没到判定线（start_time 之前）一律用安全色：那段飘带不参与判定，
## 玩家还没有"必须躲开"的义务，先闪危险色只会干扰判断。
func _approach_color(_inside: bool) -> Color:
	return color_safe
